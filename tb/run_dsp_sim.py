# =============================================================================
# SYNWAVE - tb/run_dsp_sim.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Simulation bench of the signal path: host models, Icarus Verilog testbenches and measurements on their output.

    python3 tb/run_dsp_sim.py            needs iverilog and vvp; standard library only

Everything it writes goes to build/dsp/. It drives no hardware.
"""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tb" / "model"))

import dab_model  # noqa: E402
import fm_model  # noqa: E402

WORK = ROOT / "build" / "dsp"
FM_RTL = ("synwave_sine_rom", "synwave_preemph", "synwave_rds_mod", "synwave_mpx_gen", "synwave_fm_mod", "synwave_fm_chain")


def tool(*command: str) -> str:
    print("$", " ".join(command), flush=True)
    done = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, check=False)
    print(done.stdout + done.stderr, end="", flush=True)
    if done.returncode:
        raise SystemExit(f"DSP_SIM=FAIL {command[0]} returned {done.returncode}")
    return done.stdout


def compile_bench(name: str, modules: tuple[str, ...]) -> str:
    out = f"build/dsp/{name}.vvp"
    tool("iverilog", "-g2012", "-Wall", "-o", out, *[f"rtl/{module}.sv" for module in modules], f"tb/{name}_tb.sv")
    return out


def write(name: str, lines: list[str]) -> str:
    (WORK / name).write_text("\n".join(lines) + "\n", encoding="ascii", newline="\n")
    return f"build/dsp/{name}"


def word(value: int) -> str:
    return f"{value & 0xFFFF:04x}"


def fm() -> list[str]:
    bench = compile_bench("synwave_fm_chain", FM_RTL)
    bits = write("rds_bits.txt", [str(bit) for bit in fm_model.bit_pattern()])
    found: list[str] = []
    for name, scene in fm_model.scenarios().items():
        audio, settings = scene["audio"], scene["settings"]
        mpx, iq, clipped = fm_model.run(audio, fm_model.bit_pattern(), **settings)
        muted = scene.get("muted", (0, 0))
        values = dict(
            n=len(audio), gap=scene["gap"], k=settings["k"], pinc=fm_model.PILOT_INC, dev=fm_model.DEVIATION_WORD,
            audio=fm_model.AUDIO_LEVEL, pilot=fm_model.PILOT_LEVEL, rds=fm_model.RDS_LEVEL,
            limit=int(settings.get("limit", True)), stereo=int(settings.get("stereo", True)),
            rdson=int(settings.get("rds_on", True)), carrier=settings.get("carrier", 0), mutefrom=muted[0], muteto=muted[1],
            clip=int(clipped),
        )
        files = dict(
            stim=write(f"{name}_audio.hex", [word(left) + word(right) for left, right in audio]),
            exp=write(f"{name}_expected.hex", [word(m) + word(i) + word(q) for m, (i, q) in zip(mpx, iq, strict=True)]),
            bits=bits, out=f"build/dsp/{name}_out.txt",
        )
        output = tool("vvp", "-N", bench, *[f"+{key}={value}" for key, value in {**values, **files}.items()])
        if "PASS synwave_fm_chain_tb" not in output:
            raise SystemExit(f"DSP_SIM=FAIL {name}: the testbench did not finish")
        rows = [tuple(map(int, line.split())) for line in (WORK / f"{name}_out.txt").read_text().splitlines()]
        problems = fm_model.check(name, [row[0] for row in rows], [row[1:] for row in rows])
        print(f"checks of {name}: {'ok' if not problems else problems}", flush=True)
        found += problems
    return found


def dab() -> list[str]:
    bench = compile_bench("synwave_dab_ofdm", ("synwave_dab_ofdm",))
    data = dab_model.stimulus()
    frame = dab_model.reference_frame(data)
    stimulus = write("dab_bits.hex", [f"{pair:x}" for symbol in data for pair in symbol])
    expected = write("dab_expected.hex", [word(round(s.real)) + word(round(s.imag)) for s in frame])
    output = tool("vvp", "-N", bench, f"+tol={dab_model.TOLERANCE}", f"+stim={stimulus}", f"+exp={expected}",
                  "+out=build/dsp/dab_out.txt")
    if "PASS synwave_dab_ofdm_tb" not in output:
        raise SystemExit("DSP_SIM=FAIL the DAB testbench did not finish")
    sent = [complex(*map(int, line.split())) for line in (WORK / "dab_out.txt").read_text().splitlines()]
    if len(sent) != dab_model.FRAME:
        return [f"dab: {len(sent)} samples in the output file"]
    got, error = dab_model.demodulate(sent)
    wrong = sum(a != b for x, y in zip(got, data, strict=True) for a, b in zip(x, y, strict=True))
    print(f"demodulated the simulated frame: {wrong} wrong bit pairs, constellation error {100 * error:.3f} % RMS")
    return ["dab: the simulated frame does not demodulate"] if wrong or error > 0.01 else []


def main() -> int:
    WORK.mkdir(parents=True, exist_ok=True)
    tool(sys.executable, "tb/model/test_models.py")
    found = fm() + dab()
    for problem in found:
        print(f"DSP_SIM=FAIL {problem}", file=sys.stderr)
    if not found:
        print("DSP_SIM=PASS")
    return 1 if found else 0


if __name__ == "__main__":
    raise SystemExit(main())
