# =============================================================================
# SYNWAVE - tb/run_dab_sim.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Simulation bench of the DAB chain and the output blocks: integer C++ models, vectors and Icarus Verilog testbenches.

    python3 tb/run_dab_sim.py [--mux DIRECTORY]      needs g++, iverilog and vvp; standard library only

With --mux (a checkout of SYNWAVE-MUX) the models are also compared with its reference model, written apart.
Everything it writes goes to build/dab/. It drives no hardware.
"""
from __future__ import annotations

import argparse
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / "build" / "dab"
CXX = ("g++", "-std=c++17", "-O2", "-Wall", "-Wextra", "-Werror", "-Itb/model")
CHAIN = ("synwave_dab_profile", "synwave_dab_coder", "synwave_dab_interleaver", "synwave_dab_encoder", "synwave_dab_ofdm",
         "synwave_dab_tx")
BENCHES = {
    "synwave_dab_coder": ("synwave_dab_profile", "synwave_dab_coder"),
    "synwave_carrier_sum": ("synwave_carrier_sum",),
    "synwave_eco_out": ("synwave_eco_out",),
    "synwave_jesd_tx": ("synwave_jesd_tx",),
    "synwave_dab_tx": CHAIN,
}


def tool(*command: str, limit: int = 1500) -> str:
    print("$", " ".join(command), flush=True)
    try:
        done = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, check=False, timeout=limit)
    except subprocess.TimeoutExpired:
        raise SystemExit(f"DAB_SIM=FAIL {command[0]} took more than {limit} s") from None
    print(done.stdout + done.stderr, end="", flush=True)
    if done.returncode:
        raise SystemExit(f"DAB_SIM=FAIL {command[0]} returned {done.returncode}")
    return done.stdout


def lines(name: str) -> int:
    return len((WORK / name).read_text(encoding="ascii").splitlines())


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--mux", type=Path, help="checkout of SYNWAVE-MUX to compare the models with")
    arguments = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)

    tool(*CXX, "-o", "build/dab/vectors", "tb/model/dab_vectors.cpp")
    tool("build/dab/vectors", "build/dab")
    if arguments.mux:
        include = (arguments.mux.resolve() / "include").as_posix()
        tool(*CXX, "-isystem", include, "-o", "build/dab/crosscheck", "tb/model/dab_mux_crosscheck.cpp")
        if "CROSSCHECK=PASS" not in tool("build/dab/crosscheck"):
            raise SystemExit("DAB_SIM=FAIL the cross-check did not finish")

    plusargs = ("+dir=build/dab", f"+cases={lines('coder_cases.hex')}", f"+cmds={lines('tx_cmd.hex')}")
    for name, modules in BENCHES.items():
        out = f"build/dab/{name}.vvp"
        tool("iverilog", "-g2012", "-Wall", "-o", out, *[f"rtl/{module}.sv" for module in modules], f"tb/{name}_tb.sv")
        # The modulator reads its tables from the repository root.
        if f"PASS {name}_tb" not in tool("vvp", "-N", out, *plusargs):
            raise SystemExit(f"DAB_SIM=FAIL {name}: the testbench did not finish")
    print("DAB_SIM=PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
