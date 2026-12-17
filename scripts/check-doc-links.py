#!/usr/bin/env python3
"""check-doc-links.py - verifie les liens Markdown locaux.

Ignore les liens http(s), mailto et ancres. Retourne 1 si un fichier cible
local est absent.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LINK = re.compile(r"\]\((?!https?:|#|mailto:)([^)]+)\)")
bad = 0


def main() -> int:
    global bad
    files = (
        list(ROOT.glob("*.md"))
        + list(ROOT.glob("docs/*.md"))
        + list(ROOT.glob("ci/*.md"))
        + list(ROOT.glob("tools/*/*.md"))
    )
    for md in files:
        for match in LINK.finditer(md.read_text(errors="ignore")):
            target = match.group(1).split("#")[0]
            if not target:
                continue
            path = (md.parent / target).resolve()
            if not path.exists():
                print(f"{md.relative_to(ROOT)}: lien mort vers {target}", file=sys.stderr)
                bad += 1
    if bad:
        print(f"check-doc-links: {bad} lien(s) mort(s)", file=sys.stderr)
        return 1
    print(f"check-doc-links: OK ({len(files)} fichier(s))")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
