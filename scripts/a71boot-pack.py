#!/usr/bin/env python3
"""a71boot-pack.py - format de boot brut A71BOOT (prototype M0).

Ce format est volontairement simple : un en-tête de 4 Kio, une table d'entrées
et des fichiers alignés sur 4 Kio. Il ne dépend d'aucun système de fichiers,
ce qui permet de valider d'abord le chargement MMC puis le saut dans le noyau.

Ce n'est PAS une image flashable : c'est le contenu d'une partition de boot
sur carte SD, destiné à un futur uniLoader-disk.

Format (little-endian) :

  offset 0   magic "A71BOOT1"
  offset 8   version u32
  offset 12  header_size u32 (4096)
  offset 16  entry_count u32
  offset 20  reserved u32 (0)
  offset 24  header_sha256 (32 octets, champ remis à zéro pour le calcul)
  offset 56  entries[entry_count] :
               name[48], offset u64, size u64, sha256[32]
  offset 4096 données, chaque fichier aligné sur 4096 et trié par nom.

Usage :
  ./scripts/a71boot-pack.py --output a71boot.img \
      --image Image --dtb board.dtb --initramfs initramfs.cpio.gz \
      --cmdline "console=tty0"
  ./scripts/a71boot-pack.py --verify a71boot.img
  ./scripts/a71boot-pack.py --list a71boot.img
"""

from __future__ import annotations

import argparse
import hashlib
import re
import struct
import sys
from pathlib import Path

MAGIC = b"A71BOOT1"
VERSION = 1
HEADER_SIZE = 4096
ENTRY_FMT = "<48sQQ32s"
ENTRY_SIZE = struct.calcsize(ENTRY_FMT)
HEADER_FMT = "<8sIIII32s"
HEADER_FIXED = struct.calcsize(HEADER_FMT)
MAX_ENTRIES = (HEADER_SIZE - HEADER_FIXED) // ENTRY_SIZE
NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._/-]{0,46}$")


class FormatError(Exception):
    pass


def sha256(data: bytes) -> bytes:
    return hashlib.sha256(data).digest()


def align(value: int, alignment: int = 4096) -> int:
    return (value + alignment - 1) // alignment * alignment


def read_file(path: Path) -> bytes:
    if path.is_symlink():
        raise FormatError(f"symlink refusé : {path}")
    if not path.is_file():
        raise FormatError(f"fichier absent : {path}")
    return path.read_bytes()


def make_entry(name: str, data: bytes, offset: int) -> bytes:
    if not NAME_RE.match(name) or ".." in name.split("/"):
        raise FormatError(f"nom d'entrée invalide : {name!r}")
    if len(data) > 1 << 32:
        raise FormatError(f"fichier trop grand : {name}")
    return struct.pack(ENTRY_FMT, name.encode("ascii"), offset, len(data), sha256(data))


def build_header(entries: list[bytes]) -> bytes:
    if len(entries) > MAX_ENTRIES:
        raise FormatError(f"trop d'entrées ({len(entries)} > {MAX_ENTRIES})")
    fixed = struct.pack(
        HEADER_FMT, MAGIC, VERSION, HEADER_SIZE, len(entries), 0, b"\0" * 32
    )
    body = fixed + b"".join(entries)
    header = body.ljust(HEADER_SIZE, b"\0")
    digest = sha256(header)
    return header[:24] + digest + header[56:]


def pack(files: list[tuple[str, bytes]], cmdline: str, output: Path) -> dict:
    items: list[tuple[str, bytes]] = [(name, data) for name, data in files]
    if cmdline:
        items.append(("cmdline", cmdline.encode("utf-8") + b"\n"))
    names = [name for name, _ in items]
    if len(names) != len(set(names)):
        raise FormatError("noms d'entrées dupliqués")

    items.sort(key=lambda item: item[0])
    offset = HEADER_SIZE
    entries = []
    payload = bytearray()
    layout = []
    for name, data in items:
        offset = align(offset)
        payload.extend(b"\0" * (offset - HEADER_SIZE - len(payload)))
        entries.append(make_entry(name, data, offset))
        layout.append({"name": name, "offset": offset, "size": len(data)})
        payload.extend(data)
        offset += len(data)

    header = build_header(entries)
    image = header + bytes(payload)
    image = image.ljust(align(len(image)), b"\0")
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(image)
    return {"size": len(image), "entries": layout}


def parse(image: bytes) -> tuple[dict, list[dict]]:
    if len(image) < HEADER_SIZE:
        raise FormatError("image plus courte que l'en-tête")
    if image[:8] != MAGIC:
        raise FormatError("magie A71BOOT1 absente")
    magic, version, header_size, count, reserved, header_sha = struct.unpack_from(
        HEADER_FMT, image, 0
    )
    if magic != MAGIC or version != VERSION:
        raise FormatError("version de format non supportée")
    if header_size != HEADER_SIZE:
        raise FormatError(f"header_size inattendu : {header_size}")
    if reserved != 0:
        raise FormatError("champ réservé non nul")
    if count > MAX_ENTRIES:
        raise FormatError("entry_count hors limites")

    zeroed = bytearray(image[:HEADER_SIZE])
    zeroed[24:56] = b"\0" * 32
    if sha256(bytes(zeroed)) != header_sha:
        raise FormatError("SHA-256 de l'en-tête invalide")

    entries = []
    for index in range(count):
        name_raw, offset, size, digest = struct.unpack_from(
            ENTRY_FMT, image, HEADER_FIXED + index * ENTRY_SIZE
        )
        name = name_raw.split(b"\0", 1)[0].decode("ascii", "strict")
        if not NAME_RE.match(name) or ".." in name.split("/"):
            raise FormatError(f"nom d'entrée invalide : {name!r}")
        end = offset + size
        if offset % 4096 or offset < HEADER_SIZE or end > len(image):
            raise FormatError(f"entrée hors image ou non alignée : {name}")
        if sha256(image[offset:end]) != digest:
            raise FormatError(f"SHA-256 invalide pour {name}")
        entries.append({"name": name, "offset": offset, "size": size, "sha256": digest.hex()})
    return {"version": version, "count": count}, entries


def cmd_verify(path: Path) -> int:
    header, entries = parse(read_file(path))
    print(f"OK {path} version={header['version']} entries={header['count']}")
    for entry in entries:
        print(f"  {entry['name']:<24} offset={entry['offset']:<8} size={entry['size']}")
    return 0


def cmd_list(path: Path) -> int:
    header, entries = parse(read_file(path))
    print(f"version={header['version']} entries={header['count']}")
    for entry in entries:
        print(f"{entry['name']}\t{entry['offset']}\t{entry['size']}\t{entry['sha256']}")
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(prog="a71boot-pack.py")
    parser.add_argument("--output")
    parser.add_argument("--verify")
    parser.add_argument("--list")
    parser.add_argument("--image")
    parser.add_argument("--dtb")
    parser.add_argument("--initramfs")
    parser.add_argument("--cmdline", default="")
    parser.add_argument("--extra", action="append", default=[], metavar="NOM=FILE")
    args = parser.parse_args(argv)

    try:
        if args.verify:
            return cmd_verify(Path(args.verify))
        if args.list:
            return cmd_list(Path(args.list))
        if not args.output:
            parser.error("--output est obligatoire pour créer une image")
        files: list[tuple[str, bytes]] = []
        for name, path in [
            ("Image", args.image),
            ("dtb", args.dtb),
            ("initramfs.cpio.gz", args.initramfs),
        ]:
            if path:
                files.append((name, read_file(Path(path))))
        for spec in args.extra:
            if "=" not in spec:
                raise FormatError(f"--extra attend NOM=FILE : {spec}")
            name, path = spec.split("=", 1)
            files.append((name, read_file(Path(path))))
        if not files:
            raise FormatError("aucun fichier à empaqueter")
        info = pack(files, args.cmdline, Path(args.output))
        print(f"image {args.output} : {info['size']} octets, {len(info['entries'])} entrées")
        for entry in info["entries"]:
            print(f"  {entry['name']:<24} offset={entry['offset']:<8} size={entry['size']}")
        return 0
    except FormatError as exc:
        print(f"a71boot-pack: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
