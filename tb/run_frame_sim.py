# =============================================================================
# SYNWAVE - tb/run_frame_sim.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""The frame checker against the shared cases, the same ones the C++ and Python codecs reproduce.

    python3 tb/run_frame_sim.py           needs iverilog and vvp; standard library only

Everything it writes goes to build/frame/. It drives no hardware.
"""
from __future__ import annotations

import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / "build" / "frame"


def tool(*command: str) -> str:
    done = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, check=False, timeout=300)
    if done.returncode:
        print(done.stdout + done.stderr, end="")
        raise SystemExit(f"FRAME_SIM=FAIL {command[0]} returned {done.returncode}")
    return done.stdout


def results() -> dict[str, int]:
    """The numbers of the result codes, from the generated package."""
    text = (ROOT / "rtl" / "synwave_frame_pkg.sv").read_text(encoding="utf-8")
    return {name: int(number) for name, number in re.findall(r"RESULT_(\w+) = 16'd(\d+);", text)}


def main() -> int:
    WORK.mkdir(parents=True, exist_ok=True)
    tool("iverilog", "-g2012", "-Wall", "-o", "build/frame/frame_check.vvp", "rtl/synwave_frame_pkg.sv",
         "rtl/synwave_frame_check.sv", "tb/synwave_frame_check_tb.sv")
    codes = results()
    lines = (ROOT / "tb" / "vectors" / "frame-vectors.txt").read_text(encoding="utf-8").splitlines()
    cases = [line.split() for line in lines if line and not line.startswith("#")]
    for name, result, answerable, kind, sequence, transaction, boot, generation, flags, frame in cases:
        data = bytes.fromhex(frame)
        (WORK / f"{name}.hex").write_text("".join(f"{byte:02x}\n" for byte in data), encoding="ascii")
        values = {"frame": f"build/frame/{name}.hex", "bytes": len(data), "result": codes[result],
                  "answerable": int(answerable) if result != "OK" else 1, "type": kind, "flags": flags,
                  "sequence": f"{int(sequence):x}", "transaction": f"{int(transaction):x}", "boot": f"{int(boot):x}",
                  "generation": f"{int(generation):x}", "flip": int(name == "V-03")}
        output = tool("vvp", "-N", "build/frame/frame_check.vvp", *[f"+{key}={value}" for key, value in values.items()])
        if "PASS synwave_frame_check_tb" not in output:
            print(output)
            raise SystemExit(f"FRAME_SIM=FAIL {name}")
    if len(cases) != 29:
        raise SystemExit(f"FRAME_SIM=FAIL {len(cases)} cases")
    print(f"FRAME_SIM=PASS cases={len(cases)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
