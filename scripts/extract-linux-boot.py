#!/usr/bin/env python3
"""extract-linux-boot.py - extrait Image + DTB Linux de dist/boot.img.

L'image de secours `dist/boot.img` contient le noyau mainline
6.18.0-rc1-a71+ et l'initramfs du projet (celui qui monte /dev/mmcblk2p1 et
fait switch_root). On en extrait :

  - Image-a71 : la section kernel complete (noyau + initramfs integre) ;
  - a71.dtb   : le DTB mainline A71 (ecran/Wi-Fi actifs), trouve dans le
                kernel par son modele et son compatible.

Aucun blob n'est versionne : la sortie va dans out/linux-boot/ par defaut.

Usage :
  scripts/extract-linux-boot.py [--input dist/boot.img] [--out out/linux-boot]
"""

import argparse
import hashlib
import os
import re
import struct
import sys
import zlib

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
ANDROID_MAGIC = b"ANDROID!"
ARM64_MAGIC = b"ARM\x64"
MODEL = b"Samsung Galaxy A71"
COMPATIBLE = b"samsung,a715f"


def die(message):
    print("extract-linux-boot: %s" % message, file=sys.stderr)
    return 1


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def find_dtb(kernel):
    """Trouve le DTB A71 (8x Ko) cache dans la section kernel."""
    candidates = []
    pos = 0
    while True:
        pos = kernel.find(FDT_MAGIC, pos)
        if pos < 0:
            break
        if pos + 8 <= len(kernel):
            total = struct.unpack_from(">I", kernel, pos + 4)[0]
            if 80000 <= total <= 120000 and pos + total <= len(kernel):
                blob = kernel[pos:pos + total]
                if MODEL in blob and COMPATIBLE in blob:
                    candidates.append((pos, blob))
        pos += 4
    if not candidates:
        return None, None
    # Le DTB A71 complet est le plus gros candidat.
    candidates.sort(key=lambda item: len(item[1]), reverse=True)
    return candidates[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", default="dist/boot.img")
    parser.add_argument("--out", default="out/linux-boot")
    args = parser.parse_args()

    if not os.path.isfile(args.input):
        return die("fichier absent : %s" % args.input)

    data = open(args.input, "rb").read()
    if struct.unpack_from("<8s", data, 0)[0] != ANDROID_MAGIC:
        return die("image Android absente : %s" % args.input)
    page = struct.unpack_from("<I", data, 36)[0]
    kernel_size = struct.unpack_from("<I", data, 8)[0]
    if page != 4096:
        return die("page %d inattendue (4096 attendu)" % page)
    if kernel_size == 0 or page + kernel_size > len(data):
        return die("section kernel invalide (%d octets)" % kernel_size)

    kernel = data[page:page + kernel_size]
    if kernel[0x38:0x3C] != ARM64_MAGIC:
        return die("le kernel n'est pas une Image ARM64 (magie ARM\\x64)")

    m = re.search(rb"Linux version ([^\x00\n]{1,120})", kernel)
    version = m.group(1).decode("utf-8", "replace") if m else "inconnue"

    dtb_off, dtb = find_dtb(kernel)
    if dtb is None:
        return die("DTB A71 introuvable dans la section kernel")

    # Initramfs du projet : gzip cpio qui suit le DTB et contient le
    # selecteur de mode a71 (switch_root vers la SD).
    initramfs = None
    search = dtb_off + len(dtb)
    while search < len(kernel):
        gz = kernel.find(b"\x1f\x8b\x08", search)
        if gz < 0:
            break
        try:
            inflater = zlib.decompressobj(16 + zlib.MAX_WBITS)
            raw = inflater.decompress(kernel[gz:])
            if raw.startswith(b"070701") and b"a71 mode selector" in raw:
                consumed = len(kernel[gz:]) - len(inflater.unused_data)
                initramfs = kernel[gz:gz + consumed]
                break
        except zlib.error:
            pass
        search = gz + 1
    if initramfs is None:
        return die("initramfs a71 introuvable apres le DTB")

    os.makedirs(args.out, exist_ok=True)
    image_path = os.path.join(args.out, "Image-a71")
    dtb_path = os.path.join(args.out, "a71.dtb")
    initramfs_path = os.path.join(args.out, "initramfs.cpio.gz")
    with open(image_path, "wb") as handle:
        handle.write(kernel)
    with open(dtb_path, "wb") as handle:
        handle.write(dtb)
    with open(initramfs_path, "wb") as handle:
        handle.write(initramfs)

    print("source      : %s" % args.input)
    print("kernel      : %d octets, SHA-256 %s" % (len(kernel), sha256(kernel)))
    print("version     : %s" % version)
    print("DTB         : offset 0x%x, %d octets, SHA-256 %s"
          % (dtb_off, len(dtb), sha256(dtb)))
    print("initramfs   : %d octets, SHA-256 %s"
          % (len(initramfs), sha256(initramfs)))
    print("sortie      : %s" % image_path)
    print("              %s" % dtb_path)
    print("              %s" % initramfs_path)
    print()
    print("Copier sur la partition ext4 de la SD :")
    print("  mkdir -p /mnt/a71/boot")
    print("  cp %s /mnt/a71/boot/Image-a71" % image_path)
    print("  cp %s /mnt/a71/boot/a71.dtb" % dtb_path)
    print("  cp %s /mnt/a71/boot/initramfs.cpio.gz" % initramfs_path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
