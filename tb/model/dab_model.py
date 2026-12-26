# =============================================================================
# SYNWAVE - tb/model/dab_model.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Host model of the DAB transmission mode I modulator (ETSI EN 300 401 V2.1.1, clause 14), standard library only.

The reference is computed in floating point from the formulas of the standard; rtl/synwave_dab_ofdm.sv works in fixed point
and is compared with it sample by sample within TOLERANCE.
"""
from __future__ import annotations

import cmath
import math
import random

CARRIERS = 1536
USEFUL = 2048
GUARD = 504
SYMBOL = USEFUL + GUARD
NULL = 2656
SYMBOLS = 76                    # phase reference and 75 data symbols
FRAME = NULL + SYMBOLS * SYMBOL
GAIN = 128                      # output units per carrier of unit amplitude
TOLERANCE = 2                   # largest difference per I or Q sample, in least significant bits of the 16-bit output

# Table 24: h[i][j] for j = 0..15; j = 16..31 repeats it.
H = (
    (0, 2, 0, 0, 0, 0, 1, 1, 2, 0, 0, 0, 2, 2, 1, 1),
    (0, 3, 2, 3, 0, 1, 3, 0, 2, 1, 2, 3, 2, 3, 3, 0),
    (0, 0, 0, 2, 0, 2, 1, 3, 2, 2, 0, 2, 2, 0, 1, 3),
    (0, 1, 2, 1, 0, 3, 3, 2, 2, 3, 2, 1, 2, 1, 3, 2),
)
# Table 23: (k', i, n) for each run of 32 carriers.
BLOCKS = (
    (-768, 0, 1), (-736, 1, 2), (-704, 2, 0), (-672, 3, 1), (-640, 0, 3), (-608, 1, 2), (-576, 2, 2), (-544, 3, 3),
    (-512, 0, 2), (-480, 1, 1), (-448, 2, 2), (-416, 3, 3), (-384, 0, 1), (-352, 1, 2), (-320, 2, 3), (-288, 3, 3),
    (-256, 0, 2), (-224, 1, 2), (-192, 2, 2), (-160, 3, 1), (-128, 0, 1), (-96, 1, 3), (-64, 2, 1), (-32, 3, 2),
    (1, 0, 3), (33, 3, 1), (65, 2, 1), (97, 1, 1), (129, 0, 2), (161, 3, 2), (193, 2, 1), (225, 1, 0),
    (257, 0, 2), (289, 3, 2), (321, 2, 3), (353, 1, 3), (385, 0, 0), (417, 3, 2), (449, 2, 1), (481, 1, 3),
    (513, 0, 3), (545, 3, 3), (577, 2, 3), (609, 1, 0), (641, 0, 3), (673, 3, 0), (705, 2, 1), (737, 1, 1),
)


def phase_reference() -> dict[int, int]:
    """Carrier k -> phase of the phase reference symbol in quarters of a turn (clause 14.3.2)."""
    return {first + j: (H[i][j % 16] + n) % 4 for first, i, n in BLOCKS for j in range(32)}


def interleaver() -> list[int]:
    """n -> carrier k (clause 14.6.1)."""
    value, order = 0, []
    for _ in range(USEFUL):
        if 256 <= value <= 1792 and value != 1024:
            order.append(value - 1024)
        value = (13 * value + 511) % USEFUL
    return order


def stimulus(seed: int = 300401) -> list[list[int]]:
    """75 symbols of 1536 pairs: bit 0 is p(n), bit 1 is p(n + 1536)."""
    source = random.Random(seed)
    return [[source.getrandbits(2) for _ in range(CARRIERS)] for _ in range(SYMBOLS - 1)]


def carriers(data: list[list[int]]) -> list[dict[int, complex]]:
    """z(l, k) of every symbol: phase reference, then differential modulation of the interleaved QPSK symbols."""
    order = interleaver()
    previous = {k: 1j**p for k, p in phase_reference().items()}
    out = [previous]
    for pairs in data:
        symbols = {order[n]: complex(1 - 2 * (pair & 1), 1 - 2 * (pair >> 1)) / math.sqrt(2) for n, pair in enumerate(pairs)}
        previous = {k: previous[k] * y for k, y in symbols.items()}
        out.append(previous)
    return out


def _transform(values: list[complex], sign: int) -> list[complex]:
    """Sum of values[m] e^{sign 2 pi j m n / N}; N a power of two."""
    size = len(values)
    bits = size.bit_length() - 1
    out = [values[int(format(i, f"0{bits}b")[::-1], 2)] for i in range(size)]
    half = 1
    while half < size:
        roots = [cmath.exp(sign * 1j * math.pi * j / half) for j in range(half)]
        for start in range(0, size, 2 * half):
            for j in range(half):
                a, b = start + j, start + j + half
                t = out[b] * roots[j]
                out[a], out[b] = out[a] + t, out[a] - t
        half *= 2
    return out


def reference_frame(data: list[list[int]]) -> list[complex]:
    """The frame the standard defines, scaled by GAIN, in floating point."""
    frame = [0j] * NULL
    for z in carriers(data):
        bins = [0j] * USEFUL
        for k, value in z.items():
            bins[k % USEFUL] = value
        useful = [GAIN * s for s in _transform(bins, +1)]
        frame += useful[-GUARD:] + useful
    return frame


def demodulate(frame: list[complex]) -> tuple[list[list[int]], float]:
    """The bit pairs a receiver reads from a frame, and the RMS error of the differential constellation (0..1)."""
    spectra = []
    for symbol in range(SYMBOLS):
        start = NULL + symbol * SYMBOL + GUARD
        spectra.append(_transform(frame[start:start + USEFUL], -1))
    return differential(spectra)


def differential(spectra: list[list[complex]]) -> tuple[list[list[int]], float]:
    """The same from the carriers of every symbol, indexed by k modulo 2048."""
    order = interleaver()
    data, error, count = [], 0.0, 0
    for before, after in zip(spectra, spectra[1:], strict=False):
        pairs = []
        for k in order:
            y = after[k % USEFUL] * before[k % USEFUL].conjugate()
            y /= abs(y)
            pair = (y.real < 0) | ((y.imag < 0) << 1)
            pairs.append(pair)
            error += abs(y - complex(1 - 2 * (pair & 1), 1 - 2 * (pair >> 1)) / math.sqrt(2)) ** 2
            count += 1
        data.append(pairs)
    return data, math.sqrt(error / count)


def twiddle_text() -> str:
    lines = []
    for n in range(USEFUL // 2):
        c = round(math.cos(2 * math.pi * n / USEFUL) * 65536)
        s = round(math.sin(2 * math.pi * n / USEFUL) * 65536)
        lines.append(f"{((c & 0x3FFFF) << 18) | (s & 0x3FFFF):09x}\n")
    return "// SYNWAVE - written by tb/model/dab_model.py. CERN-OHL-S-2.0.\n" + "".join(lines)


def phase_ref_text() -> str:
    phases = phase_reference()
    words = (phases.get(m if m <= 768 else m - USEFUL, 0) for m in range(USEFUL))
    return "// SYNWAVE - written by tb/model/dab_model.py. CERN-OHL-S-2.0.\n" + "".join(f"{w:x}\n" for w in words)


TABLES = {"rtl/synwave_dab_twiddle.hex": twiddle_text, "rtl/synwave_dab_phase_ref.hex": phase_ref_text}
