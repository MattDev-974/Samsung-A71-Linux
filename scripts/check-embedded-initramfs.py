#!/usr/bin/env python3
"""check-embedded-initramfs.py - verifie l'initramfs reellement integre.

Le noyau embarque l'archive produite par `build-initramfs.sh`. Ce controle
lit le binaire livre (`out/Image-embedded` ou `out/Image`), retrouve le flux
gzip cpio newc et verifie qu'il contient bien `/init` et BusyBox.

Avec `--staging DIR`, il compare aussi l'archive integree, nom par nom, a la
racine publiee par `build-initramfs.sh` (`build-a/`) : modes, tailles,
contenus et cibles de liens. C'est la reference qui attrape la regression du
2026-12-18 : `CONFIG_INITRAMFS_SOURCE` pointait sur le repertoire de
publication (`build-a/`, `build-b/`, `initramfs-a.img`, rapports) au lieu de
la racine `build-a/`, donc l'image n'avait plus de `/init`.

Codes : 0 conforme, 1 non-conforme, 2 usage, 3 entree invalide.
"""

import argparse
import hashlib
import os
import stat
import sys
import zlib

EXIT_OK = 0
EXIT_FAIL = 1
EXIT_USAGE = 2
EXIT_INPUT = 3

REQUIRED = (
    "init",
    "bin/busybox",
    "lib/ld-musl-aarch64.so.1",
)
FORBIDDEN_PREFIXES = (
    "build-a/",
    "build-b/",
    "initramfs-a",
    "initramfs-b",
    "rootfs-validation",
    "reproducibility.txt",
    "initramfs-summary.txt",
)
FORBIDDEN_EXACT = ("build-a", "build-b")


def die(code, message):
    print("check-embedded-initramfs: %s" % message, file=sys.stderr)
    return code


def parse_cpio(data):
    """Retourne [(nom, mode, payload)] pour une archive cpio newc, ou None."""
    entries = []
    i = 0
    size = len(data)
    while True:
        if i + 110 > size or data[i:i + 6] not in (b"070701", b"070702"):
            return None
        try:
            mode = int(data[i + 14:i + 22], 16)
            file_size = int(data[i + 54:i + 62], 16)
            name_size = int(data[i + 94:i + 102], 16)
        except ValueError:
            return None
        if name_size < 2 or name_size > 4096:
            return None
        name_start = i + 110
        name_end = name_start + name_size - 1
        if name_end > size:
            return None
        name = data[name_start:name_end].decode("utf-8", "replace")
        i = (name_start + name_size + 3) & ~3
        if i + file_size > size:
            return None
        payload = data[i:i + file_size]
        i = (i + file_size + 3) & ~3
        entries.append((name, mode, payload))
        if name == "TRAILER!!!":
            return entries


def find_initramfs(image):
    """Retourne (offset, entrees) du dernier cpio gzip valide, ou (None, None)."""
    with open(image, "rb") as fh:
        data = fh.read()
    end = len(data)
    scanned = 0
    while end > 2 and scanned < 4096:
        offset = data.rfind(b"\x1f\x8b\x08", 0, end)
        if offset < 0:
            break
        scanned += 1
        try:
            stream = zlib.decompressobj(31)
            archive = stream.decompress(data[offset:offset + 64 * 1024 * 1024],
                                        64 * 1024 * 1024)
        except zlib.error:
            archive = b""
        if archive[:6] in (b"070701", b"070702"):
            entries = parse_cpio(archive)
            if entries and any(name == "TRAILER!!!" for name, _, _ in entries):
                # Dernier flux du fichier = section .init.ramfs du noyau.
                return offset, entries
        end = offset
    return None, None


def staging_entries(root):
    """Reference attendue : nom -> (mode, type, empreinte)."""
    expected = {}
    for dirpath, dirnames, filenames in os.walk(root):
        rel_dir = os.path.relpath(dirpath, root)
        names = list(filenames) + [d for d in dirnames
                                   if os.path.islink(os.path.join(dirpath, d))]
        if rel_dir == ".":
            names = list(filenames) + list(dirnames)
        for name in names:
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, root)
            if rel.startswith("..") or rel == ".":
                continue
            st = os.lstat(path)
            mode = stat.S_IMODE(st.st_mode)
            if stat.S_ISLNK(st.st_mode):
                expected[rel] = (mode, "l", os.readlink(path).encode())
            elif stat.S_ISDIR(st.st_mode):
                expected[rel] = (mode, "d", b"")
            elif stat.S_ISREG(st.st_mode):
                with open(path, "rb") as fh:
                    expected[rel] = (mode, "f", hashlib.sha256(fh.read()).digest())
            else:
                expected[rel] = (mode, "?", b"")
    return expected


def embedded_entries(entries):
    result = {}
    for name, mode, payload in entries:
        if name == "TRAILER!!!":
            continue
        kind = "d" if stat.S_ISDIR(mode) else "l" if stat.S_ISLNK(mode) else "f"
        digest = b"" if kind == "d" else (
            payload.rstrip(b"\x00") if kind == "l"
            else hashlib.sha256(payload).digest())
        result[name] = (stat.S_IMODE(mode), kind, digest)
    return result


def main(argv):
    parser = argparse.ArgumentParser(prog="check-embedded-initramfs.py")
    parser.add_argument("--image", required=True)
    parser.add_argument("--staging", default=None,
                        help="racine initramfs attendue (build-a)")
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args(argv)

    try:
        offset, entries = find_initramfs(args.image)
    except OSError as exc:
        return die(EXIT_INPUT, "image illisible (%s)" % exc)

    if offset is None:
        return die(EXIT_FAIL, "aucun initramfs cpio gzip trouve dans %s" % args.image)

    embedded = embedded_entries(entries)
    problems = []

    for required in REQUIRED:
        if required not in embedded:
            problems.append("absent : %s" % required)
    if "init" in embedded and not (embedded["init"][0] & 0o111):
        problems.append("init non executable (mode 0%o)" % embedded["init"][0])
    for name in embedded:
        if name in FORBIDDEN_EXACT or name.startswith(FORBIDDEN_PREFIXES):
            problems.append("entree de build publiee : %s" % name)
        if name.startswith("/") or ".." in name.split("/"):
            problems.append("chemin invalide : %s" % name)
    if sum(1 for name in embedded if name == "init") != 1:
        problems.append("/init doit apparaitre exactement une fois")

    if args.staging:
        if not os.path.isdir(args.staging):
            return die(EXIT_INPUT, "staging absent : %s" % args.staging)
        expected = staging_entries(args.staging)
        for name in sorted(set(expected) - set(embedded)):
            problems.append("manquant dans l'image : %s" % name)
        for name in sorted(set(embedded) - set(expected)):
            problems.append("en trop dans l'image : %s" % name)
        for name in sorted(set(expected) & set(embedded)):
            if expected[name][:2] != embedded[name][:2]:
                problems.append("mode/type different : %s (%s != %s)"
                                % (name, embedded[name][:2], expected[name][:2]))
            elif expected[name][2] != embedded[name][2]:
                problems.append("contenu different : %s" % name)

    if problems:
        for problem in problems[:12]:
            print("check-embedded-initramfs: FAIL %s" % problem, file=sys.stderr)
        return EXIT_FAIL

    if not args.quiet:
        detail = " compare=%s" % args.staging if args.staging else ""
        print("check-embedded-initramfs: OK offset=%d entries=%d init=0%o busybox=yes%s"
              % (offset, len(embedded), embedded["init"][0], detail))
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
