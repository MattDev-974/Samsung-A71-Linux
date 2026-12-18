#!/usr/bin/env python3
"""make-headless-dtb.py - derive the A71 headless DTB from the kernel DTB.

The headless variant is the one loaded by U-Boot sdboot:
  * no framebuffer / GPU (the panel stays off, no DSI/PLL artefacts);
  * both RAM banks declared explicitly (6 GiB board);
  * SD card limited to high-speed, no 1.8 V (stable on the A71);
  * DWC3 forced to peripheral, PHY USB2+USB3 conserves comme la baseline
    (le PHY USB3/DP est necessaire au gadget sur l'A71 ; le DTB U-Boot
    separe, lui, reste USB2-only, cf. D-023).

Usage:
  ./scripts/make-headless-dtb.py out/dtb out/a71-headless.dtb
"""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
DTC_CANDIDATES = [
    "dtc",
    "work/kernel-build/kbuild/scripts/dtc/dtc",
    "build/kernel-out/scripts/dtc/dtc",
    "build/kernel-build/kbuild/scripts/dtc/dtc",
    "build/kernel-dist/scripts/dtc/dtc",
    "build/uboot-build/scripts/dtc/dtc",
]

MEMORY_RE = re.compile(r"(memory@80000000\s*\{[\s\S]*?\breg = )<[^>]*>;")
SD_BLOCK_RE = re.compile(r"(\bmmc@8804000\s*\{[\s\S]*?\bpinctrl-1 = <[^>]*>;\n)")
USB_BLOCK_RE = re.compile(r"(\busb@a600000[ \t]*\{[\s\S]*?\n)([ \t]*\};)")


def find_dtc() -> str:
    for candidate in DTC_CANDIDATES:
        path = shutil.which(candidate) if "/" not in candidate else str(REPO / candidate)
        if path and Path(path).is_file() and Path(path).stat().st_mode & 0o111:
            return path
    raise SystemExit("make-headless-dtb: dtc introuvable (PATH ou build/*/scripts/dtc/dtc)")


def disable_node(text: str, node: str) -> str:
    match = re.search(rf"\n([ \t]*){re.escape(node)} \{{\n", text)
    if not match:
        raise SystemExit(f"make-headless-dtb: noeud absent : {node}")
    indent = match.group(1)
    start = match.end()
    end = text.find("\n" + indent + "};", start)
    if end < 0:
        raise SystemExit(f"make-headless-dtb: fin de noeud introuvable : {node}")
    body = text[start:end]
    if re.search(r"\bstatus = \"disabled\";", body):
        return text
    return text[:start] + f"{indent}\tstatus = \"disabled\";\n" + text[start:]


def enable_node(text: str, node: str) -> str:
    match = re.search(rf"\n([ \t]*){re.escape(node)} \{{\n", text)
    if not match:
        raise SystemExit(f"make-headless-dtb: noeud absent : {node}")
    indent = match.group(1)
    start = match.end()
    end = text.find("\n" + indent + "};", start)
    if end < 0:
        raise SystemExit(f"make-headless-dtb: fin de noeud introuvable : {node}")
    body = text[start:end]
    if re.search(r"\bstatus = (\"[^\"]*\"|\[[^\]]*\]);", body):
        body = re.sub(r"\bstatus = (\"[^\"]*\"|\[[^\]]*\]);",
                      'status = "okay";', body, count=1)
    else:
        body = f'{indent}\tstatus = "okay";\n' + body
    return text[:start] + body + text[end:]


def transform(dts: str) -> str:
    # U-Boot supplies the command line; keep the DTB free of a competing one.
    dts = re.sub(r"\n\s*bootargs = \"[^\"]*\";", "", dts)

    dts = disable_node(dts, "framebuffer@9c000000")
    dts = disable_node(dts, "gpu@5000000")

    # 6 GiB board: two RAM banks (0x80000000 + 1 GiB, then 0x1_00000000 + ~4 GiB).
    dts, n = MEMORY_RE.subn(
        r"\1<0x00 0x80000000 0x00 0x80000000 0x01 0x00 0x00 0xfcb00000>;",
        dts,
        count=1,
    )
    if n != 1:
        raise SystemExit("make-headless-dtb: memory@80000000/reg introuvable")

    # SD: the A71 card slot is stable in high-speed, without 1.8 V switching.
    def sd_repl(match: re.Match[str]) -> str:
        block = match.group(1)
        if "no-1-8-v;" in block:
            return block
        return block + "\t\t\tno-1-8-v;\n\t\t\tmax-frequency = <0x2faf080>;\n"

    dts, n = SD_BLOCK_RE.subn(sd_repl, dts, count=1)
    if n != 1:
        raise SystemExit("make-headless-dtb: mmc@8804000/pinctrl introuvable")

    # USB: peripheral only, sans role switch, mais avec les deux PHY comme
    # la baseline (USB2 QUSB2 + USB3/DP QMP). Le PHY USB3 doit etre "okay" :
    # le laisser disabled casse le gadget sur l'A71.
    usb_match = USB_BLOCK_RE.search(dts)
    if not usb_match:
        raise SystemExit("make-headless-dtb: usb@a600000 introuvable")
    block = usb_match.group(1)
    block = re.sub(r'dr_mode = "otg";', 'dr_mode = "peripheral";', block)
    block = re.sub(r"\n\s*usb-role-switch;", "", block)
    dts = dts[: usb_match.start(1)] + block + dts[usb_match.end(1) :]

    dts = enable_node(dts, "phy@88e8000")

    return dts


def check(dts: str) -> None:
    checks = {
        "framebuffer disabled": r'framebuffer@9c000000\s*\{[\s\S]*?status = "disabled";',
        "gpu disabled": r'gpu@5000000\s*\{[\s\S]*?status = "disabled";',
        "memory two banks": r"memory@80000000\s*\{[\s\S]*?reg = <0x00 0x80000000 0x00 0x80000000 0x01 0x00 0x00 0xfcb00000>;",
        "sd no-1-8-v": r"mmc@8804000\s*\{[\s\S]*?no-1-8-v;",
        "sd max-frequency": r"mmc@8804000\s*\{[\s\S]*?max-frequency = <0x2faf080>;",
        "usb peripheral": r'usb@a600000\s*\{[\s\S]*?dr_mode = "peripheral";',
        "usb both phys": r'usb@a600000\s*\{[\s\S]*?phys = <0x[0-9a-f]+ 0x[0-9a-f]+ 0x00>;',
        "usb both phy names": r'usb@a600000\s*\{[\s\S]*?phy-names = "usb2-phy(?:", "|\\0)usb3-phy";',
        "usb3 phy okay": r'phy@88e8000\s*\{[\s\S]*?status = "okay";',
    }
    missing = [name for name, pattern in checks.items() if not re.search(pattern, dts)]
    if missing:
        raise SystemExit("make-headless-dtb: verification echouee : " + ", ".join(missing))


def main() -> int:
    ap = argparse.ArgumentParser(description="derive the A71 headless DTB")
    ap.add_argument("base_dtb", help="DTB compile par le noyau (out/dtb)")
    ap.add_argument("output", help="DTB headless a produire")
    ap.add_argument("--force", action="store_true", help="remplacer la sortie")
    args = ap.parse_args()

    base = Path(args.base_dtb)
    out = Path(args.output)
    if not base.is_file():
        print(f"make-headless-dtb: DTB absent : {base}", file=sys.stderr)
        return 2
    if out.exists() and not args.force:
        print(f"make-headless-dtb: sortie deja presente (utilise --force) : {out}", file=sys.stderr)
        return 2
    out.parent.mkdir(parents=True, exist_ok=True)

    dtc = find_dtc()
    dts = subprocess.run(
        [dtc, "-I", "dtb", "-O", "dts", "-o", "-", str(base)],
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
    ).stdout
    dts = transform(dts)
    check(dts)
    subprocess.run(
        [dtc, "-I", "dts", "-O", "dtb", "-o", str(out), "-"],
        input=dts,
        check=True,
        stderr=subprocess.DEVNULL,
        text=True,
    )
    # Re-decompile and verify the compiled result, not just the edited text.
    compiled = subprocess.run(
        [dtc, "-I", "dtb", "-O", "dts", "-o", "-", str(out)],
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
    ).stdout
    check(compiled)
    print(f"{out}: DTB headless genere et verifie")
    return 0


if __name__ == "__main__":
    sys.exit(main())
