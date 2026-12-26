# =============================================================================
# SYNWAVE - tb/run_dab_sim.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Simulation bench of the DAB chain and the output blocks: integer C++ models, vectors and Icarus Verilog testbenches.

    python3 tb/run_dab_sim.py [--mux DIRECTORY [--tools DIRECTORY]]      needs g++, iverilog and vvp; standard library only

With --mux (a checkout of SYNWAVE-MUX) the models are also compared with its reference model, written apart. With --tools
too (a checkout of SYNWAVE-TOOLS), an ETI(NI) stream of the multiplexer goes through the logic and is read back from the I/Q.
Everything it writes goes to build/dab/. It drives no hardware.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / "build" / "dab"
CXX = ("g++", "-std=c++17", "-O2", "-Wall", "-Wextra", "-Werror", "-Itb/model")
CHAIN = ("synwave_dab_uep", "synwave_dab_profile", "synwave_dab_coder", "synwave_dab_interleaver", "synwave_dab_encoder", "synwave_dab_ofdm",
         "synwave_dab_tx")
BENCHES = {
    "synwave_dab_coder": ("synwave_dab_uep", "synwave_dab_profile", "synwave_dab_coder"),
    "synwave_carrier_sum": ("synwave_carrier_sum",),
    "synwave_eco_out": ("synwave_eco_out",),
    "synwave_iq_correct": ("synwave_iq_correct",),
    "synwave_prbs": ("synwave_prbs_gen", "synwave_prbs_check"),
    "synwave_jesd_tx": ("synwave_jesd_tx",),
    "synwave_dab_combine": ("synwave_carrier_sum", "synwave_dab_combine"),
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


def end_to_end(mux: Path, tools: Path, simulation: str) -> None:
    """ETI(NI) of SYNWAVE-MUX through the logic, and back to ETI(NI) through a receiver."""
    sys.path.insert(0, str(ROOT / "tb" / "model"))
    import dab_end_to_end  # noqa: PLC0415

    tool(*CXX[:3], "-pthread", "-isystem", (mux / "include").as_posix(), "-o", "build/dab/muxd",
         (mux / "tools" / "synwave_muxd.cpp").as_posix())
    settings = dab_end_to_end.write_configuration(WORK)
    tool("build/dab/muxd", "--config", settings.relative_to(ROOT).as_posix())
    data = (WORK / "mux.eti").read_bytes()
    (WORK / "mux.hex").write_text("".join(f"{byte:02x}\n" for byte in data), encoding="ascii")
    counts = (f"+bytes={len(data)}", f"+used={dab_end_to_end.FRAMES}", "+bad=0", "+dropped=0", "+padded=0", "+rejected=0",
              "+compare=0")
    if "PASS synwave_dab_eti_tx_tb" not in tool("vvp", "-N", simulation, "+dir=build/dab", "+stream=mux", *counts):
        raise SystemExit("DAB_SIM=FAIL end to end: the testbench did not finish")
    dab_end_to_end.check(WORK, tools)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--mux", type=Path, help="checkout of SYNWAVE-MUX to compare the models with")
    parser.add_argument("--tools", type=Path, help="checkout of SYNWAVE-TOOLS; with --mux, checks from ETI to I/Q and back")
    arguments = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)

    tool(*CXX, "-o", "build/dab/vectors", "tb/model/dab_vectors.cpp")
    tool("build/dab/vectors", "build/dab")
    sys.path.insert(0, str(ROOT / "tb" / "model"))
    import iq_cal_model  # noqa: PLC0415

    iq_cal_model.write_vectors(WORK)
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
    out = "build/dab/synwave_dab_eti_tx.vvp"
    modules = ("synwave_dab_eti", "synwave_dab_eti_tx", *CHAIN)
    tool("iverilog", "-g2012", "-Wall", "-o", out, *[f"rtl/{module}.sv" for module in modules], "tb/synwave_dab_eti_tx_tb.sv")
    for stream in ("eti_faults", "eti_clean"):
        counts = (WORK / f"{stream}_counts.txt").read_text(encoding="ascii").split()
        if "PASS synwave_dab_eti_tx_tb" not in tool("vvp", "-N", out, "+dir=build/dab", f"+stream={stream}", *counts):
            raise SystemExit(f"DAB_SIM=FAIL {stream}: the testbench did not finish")
    if arguments.mux and arguments.tools:
        end_to_end(arguments.mux.resolve(), arguments.tools.resolve(), out)
    print("DAB_SIM=PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
