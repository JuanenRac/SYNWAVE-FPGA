# =============================================================================
# SYNWAVE - tb/model/iq_cal_model.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Integer model of rtl/synwave_iq_correct.sv, the coefficients that undo a given imperfection of an analog I/Q modulator,
and a floating-point model of that modulator. Standard library only. The imperfection is invented: nothing was measured.
"""
from __future__ import annotations

import cmath
import math
import random
from dataclasses import dataclass
from pathlib import Path

UNITY = 65536


@dataclass(frozen=True)
class Coefficients:
    gain_i: int = UNITY
    gain_q: int = UNITY
    cross: int = 0
    dc_i: int = 0
    dc_q: int = 0

    def in_window(self) -> bool:
        return (all(32768 <= g <= 98304 for g in (self.gain_i, self.gain_q)) and abs(self.cross) <= 32768
                and abs(self.dc_i) <= 4096 and abs(self.dc_q) <= 4096)


@dataclass(frozen=True)
class Modulator:
    """I on cos, `gain` times Q on -sin turned by `phase` radians, with offsets at its two inputs."""

    gain: float
    phase: float
    offset_i: float
    offset_q: float

    def radiate(self, samples) -> list[complex]:
        """The complex envelope that comes out for the (i, q) pairs `samples`."""
        sine, cosine = math.sin(self.phase), math.cos(self.phase)
        out = []
        for i, q in samples:
            y = self.gain * (q + self.offset_q)
            out.append(complex(i + self.offset_i - y * sine, y * cosine))
        return out

    def correction(self) -> Coefficients:
        """The set that makes radiate(correct(x)) equal to x times a constant: no image and no carrier."""
        scale = min(1.0, self.gain)
        return Coefficients(gain_i=round(UNITY * scale), gain_q=round(UNITY * scale * math.cos(self.phase) / self.gain),
                            cross=round(UNITY * scale * math.sin(self.phase) / self.gain),
                            dc_i=round(-self.offset_i), dc_q=round(-self.offset_q))


def _limit(x: int) -> int:
    return max(-32767, min(32767, x))


class Correction:
    """One clock at a time, as the logic."""

    def __init__(self) -> None:
        self.active = False
        self.set = Coefficients()
        self.held = (0, 0)
        self.refused = 0
        self.clipped = 0

    def apply(self, i: int, q: int) -> tuple[int, int]:
        if not self.active:
            return i, q
        c = self.set
        a = ((c.gain_i * i + 32768) >> 16) + c.dc_i
        b = ((c.gain_q * q + c.cross * i + 32768) >> 16) + c.dc_q
        if max(abs(a), abs(b)) > 32767:
            self.clipped += 1
        return _limit(a), _limit(b)

    def load(self, enable: bool, new: Coefficients) -> None:
        if not enable:
            self.active = False
        elif new.in_window():
            self.active, self.set = True, new
        else:
            self.refused += 1

    def clock(self, *, mute: bool, valid: bool, i: int, q: int, load: bool, enable: bool,
              new: Coefficients) -> tuple[bool, int, int]:
        if mute:
            self.held = (0, 0)
        elif valid:
            self.held = self.apply(i, q)        # with the set in use before this edge
        if load:
            self.load(enable, new)
        return valid, *self.held


def tone_figures(envelope: list[complex], cycles: int) -> tuple[float, float]:
    """(image, carrier) of a tone of `cycles` whole cycles in `envelope`, in dB below the tone."""
    size = len(envelope)

    def level(bin_: int) -> float:
        return abs(sum(x * cmath.exp(-2j * math.pi * bin_ * n / size) for n, x in enumerate(envelope))) / size

    tone = level(cycles)
    return (20 * math.log10(level(-cycles) / tone + 1e-12), 20 * math.log10(level(0) / tone + 1e-12))


def write_vectors(work: Path, cases: int = 4000, seed: int = 16016) -> None:
    """iq_cases.hex for tb/synwave_iq_correct_tb.sv, one clock per line, decimal:
    load enable gain_i gain_q cross dc_i dc_q mute valid i q | out_valid out_i out_q active refused clipped"""
    source = random.Random(seed)
    model = Correction()
    lines = []

    def pick(low: int, high: int) -> int:
        roll = source.random()
        return low if roll < 0.1 else high if roll < 0.2 else source.randint(low, high)

    for _ in range(cases):
        load = source.random() < 0.02
        enable = source.random() < 0.85
        new = Coefficients(pick(32768, 98304), pick(32768, 98304), pick(-32768, 32768), pick(-4096, 4096),
                           pick(-4096, 4096))
        if source.random() < 0.3:               # one value just out of the window
            name, value = source.choice((("gain_i", 32767), ("gain_i", 98305), ("gain_q", 32767), ("gain_q", 98305),
                                         ("cross", -32769), ("cross", 32769), ("dc_i", -4097), ("dc_i", 4097),
                                         ("dc_q", -4097), ("dc_q", 4097)))
            new = Coefficients(**{**new.__dict__, name: value})
        mute = source.random() < 0.05
        valid = source.random() < 0.8
        i, q = pick(-32768, 32767), pick(-32768, 32767)
        out_valid, out_i, out_q = model.clock(mute=mute, valid=valid, i=i, q=q, load=load, enable=enable, new=new)
        lines.append(f"{load:d} {enable:d} {new.gain_i} {new.gain_q} {new.cross} {new.dc_i} {new.dc_q} {mute:d} {valid:d} "
                     f"{i} {q} {out_valid:d} {out_i} {out_q} {model.active:d} {model.refused} {model.clipped}\n")
    if not (model.refused and model.clipped):
        raise SystemExit("DAB_SIM=FAIL the correction vectors exercise no refusal or no saturation")
    (work / "iq_cases.hex").write_text("".join(lines), encoding="ascii")
