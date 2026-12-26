# =============================================================================
# SYNWAVE - tb/run_dab_mux4_sim.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Simulation of four DAB ensembles in one I/Q stream (rtl/synwave_dab_mux4.sv), from ETI(NI) and checked against it.

    python3 tb/run_dab_mux4_sim.py --mux DIRECTORY --tools DIRECTORY     needs g++, iverilog and vvp; standard library only

SYNWAVE-MUX (a checkout) writes four different ensembles with sub-channels of random bytes from fixed seeds. The logic turns
the four ETI(NI) streams into one I/Q stream at 12.288 MS/s, and then:

1. the composite has to be, byte for byte, the integer model of the combiner applied to the I/Q of the four chains;
2. the I/Q of each chain has to be the one of the floating-point modulator of SYNWAVE-MUX (under 1 % RMS);
3. the carriers of each ensemble are read out of the composite, decoded and written as ETI(NI) again: the FIC of 20 CIFs
   and the sub-channels of 5 CIFs have to be the bytes sent, and SYNWAVE-TOOLS has to read the stream without errors;
4. the power outside the four blocks has to stay under -50 dB of the power inside them.

The words of the bus (rtl/synwave_dab_out.sv) carry the correction of an invented imperfection of the analog modulator: they
have to be the integer model of the correction applied to the composite, and checks 3 and 4 are made on what a model of
that modulator radiates from them. Without the correction, the images have to be seen to spoil the ensembles. A second, short
run has one bad ETI(NI) frame in one ensemble: the I/Q of the other three has to stay the same, byte for byte.

Everything it writes goes to build/dab4/. It is a simulation: it drives no hardware and says nothing about radio reception.
"""
from __future__ import annotations

import argparse
import array
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tb" / "model"))
sys.path.insert(0, str(ROOT / "tb"))

import dab_end_to_end  # noqa: E402
import dab_model  # noqa: E402
import dab_mux4_model  # noqa: E402
import dab_receive  # noqa: E402
import iq_cal_model  # noqa: E402
from run_dab_sim import CHAIN, CXX, tool  # noqa: E402

WORK = ROOT / "build" / "dab4"
# Per ensemble: identifier, label, the words of its four services and (sub-channel, kbit/s, protection).
ENSEMBLES = (
    ("4FF0", "SYNWAVE North", "North", ((1, 64, "level = 3"), (2, 32, "level = 1"),
                                        (5, 96, "protection = eep-b\nlevel = 2"), (7, 48, "protection = uep\nlevel = 3"))),
    ("4FF1", "SYNWAVE South", "South", ((3, 48, "level = 3"), (4, 40, "level = 2"),
                                        (9, 64, "protection = eep-b\nlevel = 2"), (11, 64, "protection = uep\nlevel = 3"))),
    ("4FF2", "SYNWAVE East", "East", ((6, 96, "level = 2"), (8, 16, "level = 1"),
                                      (12, 32, "protection = eep-b\nlevel = 3"), (20, 32, "protection = uep\nlevel = 3"))),
    ("4FF3", "SYNWAVE West", "West", ((10, 80, "level = 3"), (13, 56, "level = 3"),
                                      (30, 64, "protection = eep-b\nlevel = 1"), (63, 96, "protection = uep\nlevel = 3"))),
)


# Invented: 0.8 dB of gain and 6 degrees of phase between I and Q, and offsets that leak the carrier.
MODULATOR = iq_cal_model.Modulator(gain=1.1, phase=math.radians(6), offset_i=300, offset_q=-220)
FRAME_BYTES = 6144
FAULTY, BAD_FRAME = 2, 2                                    # ensemble and ETI frame of the run with a fault


def services(number: int, word: str) -> dict[int, str]:
    return {0x4001 + 16 * number + n: f"{word} {count}" for n, count in enumerate(("One", "Two", "Three", "Four"))}


def multiplexes(mux: Path) -> list[str]:
    """Writes the four ETI(NI) streams; returns the plusargs of the testbench."""
    tool(*CXX[:3], "-pthread", "-isystem", (mux / "include").as_posix(), "-o", "build/dab4/muxd",
         (mux / "tools" / "synwave_muxd.cpp").as_posix())
    plusargs = []
    for number, (ident, label, word, subchannels) in enumerate(ENSEMBLES):
        work = WORK / f"e{number}"
        work.mkdir(exist_ok=True)
        settings = dab_end_to_end.write_configuration(work, seed=5150 + number, ident_of_ensemble=ident, label_of_ensemble=label,
                                                      subchannels=subchannels, services=services(number, word))
        tool("build/dab4/muxd", "--config", settings.relative_to(ROOT).as_posix())
        data = (work / "mux.eti").read_bytes()
        (WORK / f"mux{number}.hex").write_text("".join(f"{byte:02x}\n" for byte in data), encoding="ascii")
        plusargs.append(f"+bytes{number}={len(data)}")
        plusargs.append(f"+inc{number}={dab_mux4_model.phase_word(dab_mux4_model.OFFSETS[number]):012x}")
    return plusargs


def require(good: bool, what: str) -> None:
    if not good:
        raise SystemExit(f"DAB_MUX4_SIM=FAIL {what}")


def words_of(path: Path) -> array.array:
    words = array.array("h")
    words.frombytes(path.read_bytes())
    if sys.byteorder == "big":
        words.byteswap()
    return words


def check_bus() -> list[complex]:
    """The words of the bus are the model of the correction applied to the composite; returns what the modulator radiates."""
    composite, bus = words_of(WORK / "composite.cs16"), words_of(WORK / "eco.cs16")
    require(len(bus) == len(composite), "the bus does not carry every sample")
    model = iq_cal_model.Correction()
    model.load(True, MODULATOR.correction())
    for n in range(0, len(composite), 2):
        if model.apply(composite[n], composite[n + 1]) != (bus[n], bus[n + 1]):
            raise SystemExit(f"DAB_MUX4_SIM=FAIL bus word {n // 2} is not the corrected composite")
    require(model.clipped == 0, "the correction saturates")
    print("bus: every word is the integer model of the correction applied to the composite", flush=True)

    # The images of a modulator that is not corrected fall on the ensemble at the opposite offset.
    end = dab_mux4_model.symbol_start(0, 1) + dab_mux4_model.FACTOR * dab_model.USEFUL
    errors = []
    for words in (composite, bus):
        radiated = MODULATOR.radiate(zip(words[0:2 * end:2], words[1:2 * end:2], strict=True))
        symbols = [dab_mux4_model.Symbol(radiated, dab_mux4_model.symbol_start(0, number)) for number in (0, 1)]
        errors.append([dab_model.differential([s.ensemble(offset) for s in symbols])[1] for offset in dab_mux4_model.OFFSETS])
    for number, (without, with_it) in enumerate(zip(*errors, strict=True)):
        print(f"ensemble {number} after the modulator: constellation {100 * without:.2f} % RMS without the correction, "
              f"{100 * with_it:.2f} % with it", flush=True)
        require(without > 0.04 and without > 2 * with_it, f"ensemble {number}: the invented imperfection is not seen")
    return MODULATOR.radiate(zip(bus[0::2], bus[1::2], strict=True))


def receive_all(tools: Path, composite: list[complex]) -> None:
    require(len(composite) == 5 * dab_mux4_model.FACTOR * dab_model.FRAME, "not five transmission frames of composite")
    spectra = [[] for _ in ENSEMBLES]                       # per ensemble, per frame, per symbol
    for frame in range(5):
        for lists in spectra:
            lists.append([])
        for number in range(dab_model.SYMBOLS):
            symbol = dab_mux4_model.Symbol(composite, dab_mux4_model.symbol_start(frame, number))
            for lists, offset in zip(spectra, dab_mux4_model.OFFSETS, strict=True):
                lists[frame].append(symbol.ensemble(offset))
        print(f"frame {frame}: demodulated", flush=True)
    for number, (_, _, word, subchannels) in enumerate(ENSEMBLES):
        heard = dab_receive.decode(dab_model.differential(frame) for frame in spectra[number])
        print(f"ensemble {number} at {dab_mux4_model.OFFSETS[number] / 1000:+.0f} kHz: constellation "
              f"{100 * heard.worst_error:.3f} % RMS", flush=True)
        require(heard.worst_error < 0.03, f"ensemble {number}: constellation")
        dab_end_to_end.compare(WORK / f"e{number}", tools, heard, subchannels, services(number, word))
        print(f"ensemble {number}: the ETI read from the composite is the ETI sent", flush=True)
    for frame, number in ((0, 1), (2, 40), (4, 75)):
        leak, ripple = dab_mux4_model.spectrum_figures(composite, dab_mux4_model.symbol_start(frame, number))
        print(f"frame {frame} symbol {number}: outside the four blocks {leak:.1f} dB, carriers within {ripple:.3f} dB", flush=True)
        require(leak < -50, "power outside the blocks")
        require(ripple < 0.25, "carriers of unequal level")


def fault_run(simulation: str, plusargs: list[str]) -> None:
    """One transmission frame with a bad ETI(NI) frame in one ensemble: the other three must not notice."""
    work = WORK / "fault"
    work.mkdir(exist_ok=True)
    arguments = [a for a in plusargs if not a.startswith("+bytes")] + ["+frames=1", f"+fault={FAULTY}"]
    for number in range(len(ENSEMBLES)):
        data = bytearray((WORK / f"e{number}" / "mux.eti").read_bytes()[:4 * FRAME_BYTES])
        if number == FAULTY:
            data[BAD_FRAME * FRAME_BYTES + 200] ^= 0x01            # in the main stream: its CRC fails
        (work / f"mux{number}.hex").write_text("".join(f"{byte:02x}\n" for byte in data), encoding="ascii")
        arguments.append(f"+bytes{number}={len(data)}")
    require("PASS synwave_dab_mux4_tb" in tool("vvp", "-N", simulation, "+dir=build/dab4/fault", *arguments, limit=2400),
            "the testbench with a fault did not finish")
    for number in range(len(ENSEMBLES)):
        got = (work / f"ch{number}.cs16").read_bytes()
        same = got == (WORK / f"ch{number}.cs16").read_bytes()[:len(got)]
        require(len(got) == 4 * dab_model.FRAME and same == (number != FAULTY), f"fault run: ensemble {number}")
    print(f"a bad ETI frame in ensemble {FAULTY}: counted, and the other three are the same byte for byte", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--mux", type=Path, required=True, help="checkout of SYNWAVE-MUX")
    parser.add_argument("--tools", type=Path, required=True, help="checkout of SYNWAVE-TOOLS")
    arguments = parser.parse_args()
    mux, tools = arguments.mux.resolve(), arguments.tools.resolve()
    WORK.mkdir(parents=True, exist_ok=True)

    plusargs = multiplexes(mux)
    correction = MODULATOR.correction()
    plusargs += [f"+gi={correction.gain_i}", f"+gq={correction.gain_q}", f"+cross={correction.cross}",
                 f"+dci={correction.dc_i}", f"+dcq={correction.dc_q}"]
    out = "build/dab4/synwave_dab_mux4.vvp"
    modules = ("synwave_dab_eti", "synwave_dab_eti_tx", *CHAIN, "synwave_carrier_sum", "synwave_dab_combine", "synwave_dab_mux4",
               "synwave_iq_correct", "synwave_eco_out", "synwave_prbs_gen", "synwave_prbs_check", "synwave_dab_out")
    tool("iverilog", "-g2012", "-Wall", "-o", out, *[f"rtl/{module}.sv" for module in modules], "tb/synwave_dab_mux4_tb.sv")
    require("PASS synwave_dab_mux4_tb" in tool("vvp", "-N", out, "+dir=build/dab4", *plusargs, limit=5400),
            "the testbench did not finish")

    tool(*CXX, "-o", "build/dab4/model", "tb/model/dab_mux4_composite.cpp")
    require("MODEL=PASS" in tool("build/dab4/model", "build/dab4"), "the model did not finish")
    require((WORK / "model.cs16").read_bytes() == (WORK / "composite.cs16").read_bytes(), "the composite differs from the model")
    print("composite: byte for byte the integer model", flush=True)

    for number in range(len(ENSEMBLES)):
        error = dab_end_to_end.likeness(WORK / f"ch{number}.cs16", WORK / f"e{number}" / "mux.cf32")
        print(f"ensemble {number}: I/Q of its chain against the modulator of SYNWAVE-MUX {100 * error:.3f} % RMS", flush=True)
        require(error < 0.01, f"ensemble {number}: the I/Q is not the one of the multiplexer")
    receive_all(tools, check_bus())
    fault_run(out, plusargs)
    print("DAB_MUX4_SIM=PASS (simulation)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
