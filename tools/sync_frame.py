#!/usr/bin/env python3
# =============================================================================
# SYNWAVE - tools/sync_frame.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Keeps the frame definitions and test vectors equal to the ones SYNWAVE-CORE generates.

    python tools/sync_frame.py            # copies them from SYNWAVE-CORE, next to this repository
    python tools/sync_frame.py --check    # exit 1 when a copy differs

Change a definition in SYNWAVE-CORE, never in a copy.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
COPIES = {"synwave_frame_pkg.sv": "rtl/synwave_frame_pkg.sv", "frame-vectors.txt": "tb/vectors/frame-vectors.txt"}


def text_of(path: Path) -> str | None:
    return path.read_text(encoding="utf-8").replace("\r\n", "\n") if path.is_file() else None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--core", type=Path, default=ROOT.parent / "SYNWAVE-CORE")
    options = parser.parse_args()
    differs = []
    for name, target in COPIES.items():
        wanted = text_of(options.core / "schemas" / "generated" / name)
        if wanted is None:
            print(f"FRAME=FAIL no schemas/generated/{name} in {options.core}", file=sys.stderr)
            return 1
        if wanted != text_of(ROOT / target):
            differs.append(target)
            if not options.check:
                (ROOT / target).parent.mkdir(parents=True, exist_ok=True)
                (ROOT / target).write_text(wanted, encoding="utf-8", newline="\n")
    if options.check and differs:
        print(f"FRAME=FAIL differs: {', '.join(differs)}", file=sys.stderr)
        return 1
    print(f"FRAME=PASS changed={len(differs)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
