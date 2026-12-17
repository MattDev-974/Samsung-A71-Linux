#!/usr/bin/env python3
"""check-uboot-image.py - valide une image boot.img candidate U-Boot A71.

Verifie le contrat Android/Samsung (en-tete v2, page 4096, offsets, DTB
Android, ramdisk vide, 64 Mio) puis le DTB U-Boot embarque dans le noyau
(modele A71, memoire laissee a SMEM, USB, carte SD, ecran/Wi-Fi desactives).

Lecture seule, aucune dependance hors stdlib. A lancer avant tout flash :

  scripts/check-uboot-image.py --image out/uboot/debug/boot-uboot-debug-UNTESTED.img

Codes de sortie : 0 valide, 2 usage, 3 fichier absent, 4 contrat viole.
"""

import argparse
import gzip
import hashlib
import os
import struct
import sys

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
ANDROID_MAGIC = b"ANDROID!"
UBOOT_MARKER = b"U-Boot 20"

DEFAULT_PARTITION_SIZE = 64 * 1024 * 1024
DEFAULT_ANDROID_DTB = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "artifacts", "android.dtb")

EXPECTED = {
    "kernel_addr": 0x8000,
    "ramdisk_addr": 0x1000000,
    "tags_addr": 0x100,
    "dtb_addr": 0x1F00000,
    "page_size": 4096,
    "header_version": 2,
}


class ContractError(Exception):
    pass


def fail(message):
    raise ContractError(message)


def align(value, page):
    return (value + page - 1) // page * page


def fdt_string(value):
    return value.split(b"\x00", 1)[0].decode("utf-8", "replace")


class Fdt:
    """Arbre FDT minimal : chemin -> {propriete: valeur brute}."""

    def __init__(self, blob, label="DTB"):
        if len(blob) < 40:
            fail("%s tronque" % label)
        (magic, total, off_struct, off_strings, _rsv, _ver, _last,
         _cpuid, size_strings, size_struct) = struct.unpack_from(">10I", blob, 0)
        if magic != 0xD00DFEED:
            fail("%s : magie FDT absente" % label)
        if total > len(blob):
            fail("%s : taille annoncee %d > disponible %d" % (label, total, len(blob)))
        if off_struct + size_struct > len(blob) or off_strings + size_strings > len(blob):
            fail("%s : pointeurs de structure hors fichier" % label)
        self.total = total
        self.nodes = {}
        stack = []
        pos = off_struct
        end = off_struct + size_struct
        while pos < end:
            token = struct.unpack_from(">I", blob, pos)[0]
            pos += 4
            if token == 1:  # BEGIN_NODE
                nul = blob.index(b"\x00", pos)
                name = blob[pos:nul].decode("utf-8", "replace")
                pos = align(nul + 1, 4)
                if not stack:
                    path = "/"
                elif name:
                    path = stack[-1].rstrip("/") + "/" + name
                else:
                    path = stack[-1]
                stack.append(path)
                self.nodes.setdefault(path, {})
            elif token == 2:  # END_NODE
                if not stack:
                    fail("%s : END_NODE sans noeud" % label)
                stack.pop()
            elif token == 3:  # PROP
                length, name_off = struct.unpack_from(">II", blob, pos)
                pos += 8
                start = off_strings + name_off
                nul = blob.index(b"\x00", start)
                name = blob[start:nul].decode("utf-8", "replace")
                if not stack:
                    fail("%s : propriete hors noeud" % label)
                self.nodes[stack[-1]][name] = blob[pos:pos + length]
                pos = align(pos + length, 4)
            elif token == 4:  # NOP
                pass
            elif token == 9:  # END
                break
            else:
                fail("%s : jeton FDT inconnu %d" % (label, token))
        else:
            fail("%s : structure FDT sans jeton END" % label)

    def find(self, suffix):
        matches = [p for p in self.nodes if p == suffix or p.endswith("/" + suffix)]
        if len(matches) != 1:
            fail("noeud %s introuvable ou ambigu (%d)" % (suffix, len(matches)))
        return matches[0]

    def prop(self, path, name):
        return self.nodes[path].get(name)

    def string(self, path, name):
        value = self.prop(path, name)
        return None if value is None else fdt_string(value)

    def status(self, path):
        return self.string(path, "status") or "okay"

    def u32(self, path, name):
        value = self.prop(path, name)
        if value is None or len(value) < 4:
            return None
        return struct.unpack_from(">I", value, 0)[0]

    def reg_ranges(self, path):
        value = self.prop(path, "reg")
        if not value:
            return []
        if len(value) % 16:
            fail("%s : reg de taille %d non multiple de 16" % (path, len(value)))
        ranges = []
        for off in range(0, len(value), 16):
            start, size = struct.unpack_from(">QQ", value, off)
            ranges.append((start, size))
        return ranges


def parse_header(data):
    (magic, kernel_size, kernel_addr, ramdisk_size, ramdisk_addr,
     second_size, second_addr, tags_addr, page_size, header_version,
     _os_version) = struct.unpack_from("<8s10I", data, 0)
    if magic != ANDROID_MAGIC:
        fail("magie Android absente (ANDROID!)")
    if header_version != EXPECTED["header_version"]:
        fail("header_version %d != %d" % (header_version, EXPECTED["header_version"]))
    if page_size != EXPECTED["page_size"]:
        fail("page_size %d != %d" % (page_size, EXPECTED["page_size"]))
    name = fdt_string(data[48:64])
    cmdline = fdt_string(data[64:64 + 512])
    if name != "a71":
        fail("name %r != 'a71'" % name)
    if not cmdline.startswith("console=tty0"):
        fail("cmdline %r ne commence pas par console=tty0" % cmdline)
    if second_size != 0 or second_addr != 0:
        fail("section second non vide (%d/%#x)" % (second_size, second_addr))
    recovery_dtbo_size = struct.unpack_from("<I", data, 1632)[0]
    header_size = struct.unpack_from("<I", data, 1644)[0]
    if recovery_dtbo_size != 0:
        fail("recovery_dtbo non vide (%d)" % recovery_dtbo_size)
    if header_size != 1660:
        fail("header_size %d != 1660" % header_size)
    header = {
        "kernel_size": kernel_size, "kernel_addr": kernel_addr,
        "ramdisk_size": ramdisk_size, "ramdisk_addr": ramdisk_addr,
        "tags_addr": tags_addr, "page_size": page_size,
        "header_version": header_version, "name": name, "cmdline": cmdline,
    }
    for key in ("kernel_addr", "ramdisk_addr", "tags_addr"):
        if header[key] != EXPECTED[key]:
            fail("%s %#x != %#x" % (key, header[key], EXPECTED[key]))
    if kernel_size == 0 or ramdisk_size == 0:
        fail("sections kernel/ramdisk vides")
    for key in ("kernel_size", "ramdisk_size"):
        if header[key] > DEFAULT_PARTITION_SIZE:
            fail("%s %d > 64 Mio" % (key, header[key]))
    header["dtb_size"] = struct.unpack_from("<I", data, 1648)[0]
    header["dtb_addr"] = struct.unpack_from("<Q", data, 1652)[0]
    if header["dtb_size"] == 0:
        fail("section dtb vide (obligatoire pour sboot)")
    if header["dtb_addr"] != EXPECTED["dtb_addr"]:
        fail("dtb_addr %#x != %#x" % (header["dtb_addr"], EXPECTED["dtb_addr"]))
    return header


def section_offsets(header):
    page = header["page_size"]
    k_off = page
    r_off = k_off + align(header["kernel_size"], page)
    d_off = r_off + align(header["ramdisk_size"], page)
    return k_off, r_off, d_off


def check_ramdisk(blob):
    if blob[:2] != b"\x1f\x8b":
        fail("ramdisk : pas un gzip")
    try:
        raw = gzip.decompress(blob)
    except OSError as exc:
        fail("ramdisk : gzip illisible (%s)" % exc)
    if not raw.startswith(b"070701"):
        fail("ramdisk : cpio newc attendu")
    pos = 0
    names = []
    while pos + 110 <= len(raw):
        header = raw[pos:pos + 110]
        namesize = int(header[94:102], 16)
        filesize = int(header[54:62], 16)
        name = raw[pos + 110:pos + 110 + namesize - 1].decode("utf-8", "replace")
        names.append(name)
        if name == "TRAILER!!!":
            break
        pos = align(pos + 110 + namesize, 4) + align(filesize, 4)
    else:
        fail("ramdisk : en-tete cpio sans TRAILER!!!")
    if not set(names).issubset({".", "TRAILER!!!"}) or names[-1] != "TRAILER!!!":
        fail("ramdisk : contenu inattendu %s" % names[:4])


def embedded_fdt(kernel):
    if kernel[:4] == b"\x7fELF":
        fail("noyau : binaire ELF (sboot attend un binaire brut)")
    if UBOOT_MARKER not in kernel:
        fail("noyau : marqueur U-Boot absent (mauvais u-boot.bin ?)")
    idx = kernel.rfind(FDT_MAGIC)
    if idx < 0:
        fail("noyau : DTB U-Boot embarque absent")
    total = struct.unpack_from(">I", kernel, idx + 4)[0]
    if idx + total != len(kernel):
        fail("noyau : DTB a l'offset %d, taille %d, mais noyau de %d octets"
             % (idx, total, len(kernel)))
    return Fdt(kernel[idx:idx + total], "DTB U-Boot"), idx


def check_embedded_dtb(dtb, variant):
    root_compat = dtb.string("/", "compatible") or ""
    model = dtb.string("/", "model") or ""
    if "samsung,a715f" not in root_compat:
        fail("DTB U-Boot : compatible samsung,a715f absent (%r)" % root_compat)
    if "Samsung" not in model:
        fail("DTB U-Boot : model inattendu %r" % model)

    memory = [p for p in dtb.nodes if p == "/memory" or p.startswith("/memory@")]
    if not memory:
        fail("DTB U-Boot : noeud /memory absent")
    ranges = []
    for path in memory:
        ranges.extend(dtb.reg_ranges(path))
    if variant == "safe":
        expected = [
            (0x80000000, 0x80000000),
            (0x100000000, 0xFCB00000),
        ]
        if ranges != expected:
            fail("variante safe : /memory %s != deux plages uniLoader %s"
                 % ([(hex(a), hex(b)) for a, b in ranges],
                    [(hex(a), hex(b)) for a, b in expected]))
        memory_mode = "deux plages uniLoader (~5,95 Gio)"
    elif variant is not None:
        if ranges and any(size for _, size in ranges):
            fail("DTB U-Boot : /memory non vide ; laisser SMEM decider "
                 "(voir docs/UBOOT-PORT.md)")
    if variant is None:
        if any(size for _, size in ranges):
            memory_mode = "deux plages (variante non encore verifiee)"
        else:
            memory_mode = "vide -> SMEM"
    elif variant != "safe":
        memory_mode = "vide -> SMEM"

    usb = dtb.find("usb@a600000")
    dr_mode = dtb.string(usb, "dr_mode")
    role_switch = dtb.prop(usb, "usb-role-switch") is not None
    if dr_mode not in ("otg", "peripheral"):
        fail("DTB U-Boot : dr_mode %r inattendu" % dr_mode)
    if variant == "base":
        if dr_mode != "otg":
            fail("variante base : dr_mode %r != 'otg'" % dr_mode)
        if not role_switch:
            fail("variante base : usb-role-switch absent")
    elif variant is not None:
        if dr_mode != "peripheral":
            fail("variante %s : dr_mode %r != 'peripheral'" % (variant, dr_mode))
        if role_switch:
            fail("variante %s : usb-role-switch encore present" % variant)
        if len(dtb.prop(usb, "phys") or b"") != 4:
            fail("variante %s : un seul PHY (QUSB2) attendu dans phys" % variant)
        if dtb.string(usb, "phy-names") != "usb2-phy":
            fail("variante %s : phy-names %r != 'usb2-phy'"
                 % (variant, dtb.string(usb, "phy-names")))

    mmc = dtb.find("mmc@8804000")
    quirks = dtb.prop(mmc, "no-1-8-v") is not None
    freq = dtb.u32(mmc, "max-frequency")
    if dtb.status(mmc) != "okay":
        fail("DTB U-Boot : carte SD mmc@8804000 non activee")
    if variant == "safe":
        if not quirks:
            fail("variante safe : no-1-8-v absent sur mmc@8804000")
        if freq != 50000000:
            fail("variante safe : max-frequency %r != 50000000" % freq)
    elif variant is not None:
        if quirks:
            fail("variante %s : no-1-8-v present (patch SD inattendu)" % variant)

    display = dtb.find("display-subsystem@ae00000")
    if dtb.status(display) != "disabled":
        fail("DTB U-Boot : display-subsystem doit rester desactive (headless)")
    wifi = dtb.find("wifi@18800000")
    if dtb.status(wifi) != "disabled":
        fail("DTB U-Boot : Wi-Fi doit rester desactive dans U-Boot")

    chosen = [p for p in dtb.nodes
              if p.startswith("/chosen/") and dtb.string(p, "compatible") == "simple-framebuffer"]
    if not chosen:
        fail("DTB U-Boot : simple-framebuffer absent de /chosen")
    fb = chosen[0]
    width, height = dtb.u32(fb, "width"), dtb.u32(fb, "height")
    if (width, height) != (1080, 2400):
        fail("DTB U-Boot : framebuffer %rx%r != 1080x2400" % (width, height))
    return {
        "dr_mode": dr_mode,
        "sd_quirks": quirks,
        "sd_freq": freq,
        "framebuffer": "%dx%d" % (width, height),
        "memory": memory_mode,
    }


def detect_variant(props):
    if props["dr_mode"] == "otg":
        return "base"
    return "safe" if props["sd_quirks"] else "debug"


def main():
    parser = argparse.ArgumentParser(
        description="Valide un boot.img U-Boot A71 avant flash (lecture seule).")
    parser.add_argument("--image", required=True)
    parser.add_argument("--variant", choices=("base", "debug", "safe", "sdboot"))
    parser.add_argument("--boot-partition-size", type=int, default=DEFAULT_PARTITION_SIZE)
    parser.add_argument("--android-dtb", default=DEFAULT_ANDROID_DTB)
    parser.add_argument("--expect-sha256")
    args = parser.parse_args()

    if args.boot_partition_size <= 0:
        parser.error("--boot-partition-size doit etre positif")
    if not os.path.isfile(args.image):
        print("check-uboot-image: fichier absent : %s" % args.image, file=sys.stderr)
        return 3

    size = os.path.getsize(args.image)
    try:
        if size > args.boot_partition_size:
            fail("image %d > partition %d" % (size, args.boot_partition_size))
        with open(args.image, "rb") as handle:
            data = handle.read()
        digest = hashlib.sha256(data).hexdigest()
        if args.expect_sha256 and digest != args.expect_sha256:
            fail("SHA-256 %s != attendu %s" % (digest, args.expect_sha256))
        header = parse_header(data)
        if header["page_size"] != EXPECTED["page_size"]:
            fail("page_size inattendu")
        k_off, r_off, d_off = section_offsets(header)
        if d_off + header["dtb_size"] > len(data):
            fail("sections hors image (dtb a l'offset %d)" % d_off)
        if len(data) % header["page_size"]:
            fail("taille d'image non multiple de la page")
        if data[-64:-60] == b"AVBf":
            fail("footer AVB present (doit etre absent)")

        kernel = data[k_off:k_off + header["kernel_size"]]
        ramdisk = data[r_off:r_off + header["ramdisk_size"]]
        dtb_section = data[d_off:d_off + header["dtb_size"]]
        check_ramdisk(ramdisk)

        android = None
        if os.path.isfile(args.android_dtb):
            with open(args.android_dtb, "rb") as handle:
                android = handle.read()
            if dtb_section != android:
                fail("section dtb != %s (hash %s)" % (
                    args.android_dtb, hashlib.sha256(dtb_section).hexdigest()))
            Fdt(android, "DTB Android")
        else:
            fail("DTB Android de reference absent : %s" % args.android_dtb)

        fdt, fdt_off = embedded_fdt(kernel)
        dtb_variant = "safe" if args.variant == "sdboot" else args.variant
        props = check_embedded_dtb(fdt, dtb_variant)
        detected = detect_variant(props)
        if args.variant:
            wanted = "safe" if args.variant == "sdboot" else args.variant
            if detected != wanted:
                fail("variante detectee %s != attendue %s" % (detected, args.variant))
        expected = args.variant or detected
        if not args.variant:
            check_embedded_dtb(fdt, expected)
        if expected in ("debug", "safe"):
            if b"bootcmd=run fastboot" not in kernel:
                fail("environnement headless absent : bootcmd=run fastboot")
            if b"fastboot_addr_r" not in kernel:
                fail("environnement headless absent : fastboot_addr_r")
            if b"bootcmd=fastboot usb 0" in kernel:
                fail("environnement : bootcmd utilise l'adresse Kconfig hors RAM")
        elif expected == "sdboot":
            if b"bootcmd=run sdboot" not in kernel:
                fail("environnement sdboot absent : bootcmd=run sdboot")
            if b"sdboot=ext4load mmc 2:1" not in kernel:
                fail("environnement sdboot absent : chargement ext4load mmc 2:1")
            if b"run fastboot" not in kernel:
                fail("environnement sdboot : fallback fastboot absent")

        print("image          : %s" % args.image)
        print("taille         : %d octets (partition %d)" % (size, args.boot_partition_size))
        print("sha256         : %s" % digest)
        print("header         : v%d, page %d" % (header["header_version"], header["page_size"]))
        print("kernel         : %d octets, DTB U-Boot a +%d (%d octets)"
              % (header["kernel_size"], fdt_off, fdt.total))
        print("ramdisk        : %d octets (cpio.gz vide)" % header["ramdisk_size"])
        print("dtb Android    : %d octets, SHA-256 identique a %s"
              % (header["dtb_size"], os.path.basename(args.android_dtb)))
        print("variante       : %s" % expected)
        print("usb            : dr_mode=%s" % props["dr_mode"])
        print("carte SD       : %s, max-frequency=%s"
              % ("no-1-8-v" if props["sd_quirks"] else "mainline",
                 props["sd_freq"] if props["sd_freq"] is not None else "defaut"))
        print("memoire        : %s" % props["memory"])
        print("simplefb       : %s" % props["framebuffer"])
        print("ecran/Wi-Fi    : desactives")
        print("RESULTAT       : CONTRAT OK")
        return 0
    except ContractError as exc:
        print("check-uboot-image: CONTRAT VIOLE : %s" % exc, file=sys.stderr)
        return 4
    except (OSError, struct.error, ValueError) as exc:
        print("check-uboot-image: erreur : %s" % exc, file=sys.stderr)
        return 4


if __name__ == "__main__":
    sys.exit(main())
