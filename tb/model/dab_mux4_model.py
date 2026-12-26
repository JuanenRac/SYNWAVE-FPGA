# =============================================================================
# SYNWAVE - tb/model/dab_mux4_model.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Host side of the four DAB ensembles in one I/Q stream (rtl/synwave_dab_mux4.sv), standard library only: the interpolation
filter, the frequency of each ensemble, and a demodulator that reads the four of them out of the 12.288 MS/s stream.

The demodulator needs no channel filter: its window is one useful symbol of 12 288 samples, over which every carrier of every
ensemble is a whole number of cycles, so the carriers of one ensemble do not reach the bins of another. It has no
synchronisation: it knows where each symbol starts and the phase of the oscillators, and sees no noise or channel.
"""
from __future__ import annotations

import cmath
import math

import dab_model

FACTOR = 6                                      # 2.048 to 12.288 MS/s
RATE = 6 * 2_048_000
PHASE_TAPS = 16                                 # taps of each of the six phases of the filter
TAPS = FACTOR * PHASE_TAPS
CUTOFF = 1_024_000                              # half way from the edge of an ensemble (768 kHz) to its first image
BETA = 6.2                                      # Kaiser window, about 60 dB
# Four adjacent blocks of band III (1.712 MHz apart), around their middle: the offsets of the testbench.
OFFSETS = (-2_568_000, -856_000, 856_000, 2_568_000)
CARRIERS = range(-768, 769)


def _bessel(x: float) -> float:
    total, term = 1.0, 1.0
    for n in range(1, 40):
        term *= (x / (2 * n)) ** 2
        total += term
    return total


def coefficients() -> list[int]:
    """The filter in Q1.16; every phase adds to about 1."""
    middle = (TAPS - 1) / 2
    ratio = 2 * CUTOFF / RATE * FACTOR          # cutoff as a fraction of the input Nyquist frequency
    out = []
    for n in range(TAPS):
        t = ratio * (n - middle) / FACTOR
        window = _bessel(BETA * math.sqrt(1 - ((n - middle) / middle) ** 2)) / _bessel(BETA)
        out.append(round(65536 * ratio * math.sin(math.pi * t) / (math.pi * t) * window))
    return out


def coefficient_text() -> str:
    return "// SYNWAVE - written by tb/model/dab_mux4_model.py. CERN-OHL-S-2.0.\n" + "".join(
        f"{value & 0x3FFFF:05x}\n" for value in coefficients())


TABLES = {"rtl/synwave_dab_interp6.hex": coefficient_text}


def response(frequency: float) -> float:
    """Gain of the filter at `frequency` hertz of the output rate, relative to 1."""
    total = sum(h * cmath.exp(-2j * math.pi * frequency * n / RATE) for n, h in enumerate(coefficients()))
    return abs(total) / (FACTOR * 65536)


def phase_word(offset: int) -> int:
    """A frequency as a fraction of the output rate times 2^48, rounded, as a 48-bit two's complement word."""
    return round(offset * 2**48 / RATE) & (2**48 - 1)


class Symbol:
    """The spectrum of one useful symbol: `start` is the sample of the composite stream where its window begins."""

    def __init__(self, samples, start: int) -> None:
        window = samples[start:start + FACTOR * dab_model.USEFUL]
        self.parts = [dab_model._transform(window[r::FACTOR], -1) for r in range(FACTOR)]
        self.start = start

    def bin(self, index: int) -> complex:
        """Sum of x[n] e^{-2 pi j n index / 12288} over the window."""
        size = FACTOR * dab_model.USEFUL
        return sum(part[index % dab_model.USEFUL] * cmath.exp(-2j * math.pi * r * index / size)
                   for r, part in enumerate(self.parts))

    def ensemble(self, offset: int) -> list[complex]:
        """The carriers of the ensemble at `offset` hertz (a whole number of kHz), indexed by k modulo 2048, with the phase
        its oscillator had at the start of the window taken away."""
        step, size = offset // 1000, FACTOR * dab_model.USEFUL
        back = cmath.exp(-2j * math.pi * (step * self.start % size) / size)
        out = [0j] * dab_model.USEFUL
        for k in CARRIERS:
            if k:
                out[k % dab_model.USEFUL] = self.bin((step + k) % size) * back
        return out


def symbol_start(frame: int, symbol: int) -> int:
    """First sample of the composite stream of the window of `symbol` (0: phase reference) of transmission frame `frame`."""
    return FACTOR * (frame * dab_model.FRAME + dab_model.NULL + symbol * dab_model.SYMBOL + dab_model.GUARD)


def spectrum_figures(samples, start: int, offsets=OFFSETS) -> tuple[float, float]:
    """(power outside the ensembles over power inside them, in dB; largest deviation of a carrier from the mean, in dB)."""
    symbol = Symbol(samples, start)
    size = FACTOR * dab_model.USEFUL
    power = [abs(symbol.bin(index)) ** 2 for index in range(size)]
    inside = {(offset // 1000 + k) % size for offset in offsets for k in CARRIERS}
    carriers = [power[(offset // 1000 + k) % size] for offset in offsets for k in CARRIERS if k]
    mean = sum(carriers) / len(carriers)
    leak = sum(p for index, p in enumerate(power) if index not in inside) / sum(power[index] for index in inside)
    ripple = max(abs(10 * math.log10(p / mean)) for p in carriers)
    return 10 * math.log10(leak + 1e-30), ripple
