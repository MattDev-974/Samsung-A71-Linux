#!/usr/bin/env python3
"""check-sd-image.py - coherence entre l'image SD et l'environnement U-Boot.

Verifie, sans monter ni utiliser de loop device :

  * une table MBR valide avec une partition de type 83 ;
  * la partition referencee par `sdboot=ext4load mmc C:P` dans
    uboot/env/a71-sdboot.env ;
  * le label ext4 A71ROOT sur cette partition ;
  * la presence de /boot/Image-embedded, /boot/a71-headless.dtb et
    /etc/alpine-release (si debugfs est disponible).

Lecture seule. Codes : 0 ok, 1 incoherence, 2 usage.
"""

from __future__ import annotations

import argparse
import re
import shutil
import struct
import subprocess
import sys
from pathlib import Path

MAGIC_EXT4 = 0xEF53
TYPE_LINUX = 0x83


def fail(msg: str) -> None:
    print(f"check-sd-image: {msg}", file=sys.stderr)
    raise SystemExit(1)


def mbr_partitions(data: bytes) -> list[dict[str, int]]:
    if len(data) < 512 or data[510:512] != b"\x55\xaa":
        fail("signature MBR absente (0x55AA)")
    parts: list[dict[str, int]] = []
    for i in range(4):
        entry = data[446 + 16 * i : 446 + 16 * (i + 1)]
        ptype = entry[4]
        start, size = struct.unpack_from("<II", entry, 8)
        if ptype == 0 or size == 0:
            continue
        parts.append({"index": i + 1, "type": ptype, "start": start, "size": size})
    if not parts:
        fail("aucune partition MBR")
    return parts


def ext4_superblock(image: Path, start_lba: int) -> tuple[str, int]:
    offset = start_lba * 512 + 1024
    with image.open("rb") as fh:
        fh.seek(offset)
        sb = fh.read(1024)
    if len(sb) < 1024:
        fail("superbloc ext4 tronque")
    magic = struct.unpack_from("<H", sb, 0x38)[0]
    if magic != MAGIC_EXT4:
        fail(f"magic ext4 absent (0x{magic:04x})")
    label = sb[0x78:0x88].split(b"\x00", 1)[0].decode("ascii", "replace")
    return label, magic


def env_partition(env: Path) -> tuple[int, int]:
    text = env.read_text(errors="replace")
    match = re.search(r"^sdboot=.*?mmc\s+(\d+):(\d+)", text, re.MULTILINE)
    if not match:
        fail(f"{env}: ligne sdboot sans 'mmc C:P'")
    return int(match.group(1)), int(match.group(2))


def debugfs_has(image: Path, offset: int, path: str) -> bool:
    if not shutil.which("debugfs"):
        return True
    out = subprocess.run(
        ["debugfs", "-R", f"stat {path}", f"{image}?offset={offset}"],
        capture_output=True,
        text=True,
        check=False,
    ).stdout
    return "Type: regular" in out


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", required=True, type=Path)
    default_env = Path(__file__).resolve().parent.parent / "uboot/env/a71-sdboot.env"
    parser.add_argument("--env", type=Path, default=default_env)
    args = parser.parse_args()

    if not args.image.is_file():
        fail(f"image absente : {args.image}")
    if not args.env.is_file():
        fail(f"environnement absent : {args.env}")

    controller, part_no = env_partition(args.env)
    if part_no < 1 or part_no > 4:
        fail(f"partition {part_no} invalide dans {args.env}")
    parts = mbr_partitions(args.image.read_bytes()[:512])
    part = next((p for p in parts if p["index"] == part_no), None)
    if part is None:
        fail(f"partition {part_no} absente de l'image")
    if part["type"] != TYPE_LINUX:
        fail(f"partition {part_no} type 0x{part['type']:02x}, attendu 0x83")
    label, _ = ext4_superblock(args.image, part["start"])
    if label != "A71ROOT":
        fail(f"label ext4 '{label}', attendu A71ROOT")

    offset = part["start"] * 512
    for path in ("/boot/Image-embedded", "/boot/a71-headless.dtb", "/etc/alpine-release"):
        if not debugfs_has(args.image, offset, path):
            fail(f"{path} absent de la partition A71ROOT")

    print(
        f"check-sd-image: OK image={args.image} mmc {controller}:{part_no} "
        f"start={part['start']} label={label}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
