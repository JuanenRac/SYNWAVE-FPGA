# =============================================================================
# SYNWAVE - tb/model/fm_model.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Host model of the FM chain, standard library only.

`run` is the fixed-point twin of rtl/synwave_fm_chain.sv and gives its expected samples bit for bit. `check` measures a
multiplex and its I/Q against floating-point figures (ITU-R BS.450, IEC 62106), whether they come from the model or from the
simulation. Levels and rates here are example values for the simulation, not the settings of any equipment.
"""
from __future__ import annotations

import cmath
import math
import random

RATE = 456_000                  # example sample rate: eight times the RDS subcarrier
PILOT = 19_000
BIT_SAMPLES = 384               # RATE / 1187.5
FULL = 32767                    # maximum deviation
DEVIATION = 75_000              # Hz at full scale
PILOT_INC = round(PILOT * 2**32 / RATE)
DEVIATION_WORD = round(DEVIATION * 2**32 / RATE)
AUDIO_LEVEL = round(0.87 * FULL)
PILOT_LEVEL = round(0.09 * FULL)
RDS_LEVEL = round(0.03 * FULL)


def preemph_k(tau: float) -> int:
    """Q.12 coefficient of the pre-emphasis for a time constant in seconds; 0 means flat."""
    if not tau:
        return 0
    a = math.exp(-1 / (tau * RATE))
    return round(a / (1 - a) * 4096)


# --- Tables -------------------------------------------------------------------

def sine_table() -> list[int]:
    return [round(FULL * math.sin((i + 0.5) * math.pi / 2048)) for i in range(1024)]


def _shaping(t: float) -> float:
    """Impulse response of the RDS shaping filter cos(pi f td / 4), t in bit periods, 1 at t = 0."""
    d = 1 - 64 * t * t
    return math.pi / 4 if abs(d) < 1e-9 else math.cos(4 * math.pi * t) / d


def biphase_pulse(t: float) -> float:
    """One shaped biphase symbol: a positive impulse at 0 and a negative one half a bit later."""
    return _shaping(t) - _shaping(t - 0.5)


def pulse_table() -> list[int]:
    """Address {age[1:0], position[7:0]}: the pulse of the bit that is `age` bits old."""
    raw = [biphase_pulse(p / 256 + age - 1.75) for age in range(4) for p in range(256)]
    peak = max(sum(abs(raw[age * 256 + p]) for age in range(4)) for p in range(256))
    return [int(value * FULL / peak) for value in raw]


HEADER = "// SYNWAVE - written by tb/model/{0}. CERN-OHL-S-2.0.\n"


def table_text(name: str) -> str:
    values = sine_table() if name == "sine" else pulse_table()
    return HEADER.format("fm_model.py") + "".join(f"{v & 0xFFFF:04x}\n" for v in values)


TABLES = {"rtl/synwave_sine_table.hex": lambda: table_text("sine"), "rtl/synwave_rds_pulse.hex": lambda: table_text("pulse")}


# --- Fixed-point twin ---------------------------------------------------------

def run(samples: list[tuple[int, int]], bits: list[int], *, k: int, audio: int = AUDIO_LEVEL, pilot: int = PILOT_LEVEL,
        rds: int = RDS_LEVEL, limit: bool = True, stereo: bool = True, rds_on: bool = True, carrier: int = 0):
    """(mpx, [(i, q)], clipped) for audio samples (left, right) and the RDS data bits."""
    quarter, pulses = sine_table(), pulse_table()

    def sine(phase12: int) -> int:
        index = phase12 & 1023
        value = quarter[1023 - index if phase12 & 1024 else index]
        return -value if phase12 & 2048 else value

    mpx_out, iq_out = [], []
    left1 = right1 = phase = fm_phase = 0
    cycle, bit_start, encoded, taken, clipped = 0, True, 0, 0, False
    symbols: list[int] = []
    for left, right in samples:
        channels = []
        for x, x1 in ((left, left1), (right, right1)):
            y = x + ((k * (x - x1)) >> 12)
            level = (y * audio) >> 15
            if limit and abs(level) > audio:
                level = audio if level > 0 else -audio
                clipped = True
            channels.append(level)
        left1, right1 = left, right
        if bit_start:
            encoded ^= bits[taken % len(bits)]
            taken += 1
            symbols = [1 if encoded else -1] + symbols[:3]
        position = (cycle << 4) | (phase >> 28)
        shaped = sum(sign * pulses[age * 256 + position] for age, sign in enumerate(symbols))
        mid = (channels[0] + channels[1]) >> 1
        side = (channels[0] - channels[1]) >> 1
        total = mid
        if stereo:
            total += (side * sine((phase << 1 & 0xFFFFFFFF) >> 20)) >> 15
            total += (pilot * sine(phase >> 20)) >> 15
        if rds_on:
            total += (((shaped * sine((phase * 3 & 0xFFFFFFFF) >> 20)) >> 15) * rds) >> 15
        if abs(total) > FULL:
            total = FULL if total > 0 else -FULL
            clipped = True
        mpx_out.append(total)
        carry = phase + PILOT_INC >= 2**32
        phase = (phase + PILOT_INC) & 0xFFFFFFFF
        bit_start = carry and cycle == 15
        if carry:
            cycle = (cycle + 1) & 15
        fm_phase = (fm_phase + carrier + ((total * DEVIATION_WORD) >> 15)) & 0xFFFFFFFF
        iq_out.append((sine(((fm_phase >> 20) + 1024) & 4095), sine(fm_phase >> 20)))
    return mpx_out, iq_out, clipped


# --- Scenarios ----------------------------------------------------------------

SKIP, WINDOW = 400, 45_600      # the window is 0.1 s: every tone below has whole periods in it
LENGTH = SKIP + WINDOW
TONES = (1_000, 5_000, 10_000, 15_000)


def _tone(frequency: float, amplitude: float, n: int) -> int:
    return round(amplitude * FULL * math.sin(2 * math.pi * frequency * n / RATE))


def bit_pattern() -> list[int]:
    source = random.Random(62106)
    return [source.getrandbits(1) for _ in range(256)]


def scenarios() -> dict[str, dict]:
    """Name -> settings of `run`, the audio, and what the testbench does (clocks per sample, muted range)."""
    loud = [(_tone(10_000, 1.0, n), -_tone(10_000, 1.0, n)) for n in range(LENGTH)]
    four = [(sum(_tone(f, 0.02, n) for f in TONES),) * 2 for n in range(LENGTH)]
    mixed = [(_tone(1_000, 0.5, n), _tone(3_000, 0.3, n)) for n in range(LENGTH)]
    return {
        "stereo": dict(audio=mixed, settings=dict(k=0), gap=1),
        "preemph50": dict(audio=four, settings=dict(k=preemph_k(50e-6), stereo=False, rds_on=False), gap=1),
        "preemph75": dict(audio=four, settings=dict(k=preemph_k(75e-6), stereo=False, rds_on=False), gap=1),
        "limited": dict(audio=loud, settings=dict(k=preemph_k(75e-6)), gap=1),
        "unlimited": dict(audio=loud, settings=dict(k=preemph_k(75e-6), limit=False), gap=1),
        "offset": dict(audio=mixed[:4000], settings=dict(k=preemph_k(50e-6), carrier=round(100_000 * 2**32 / RATE)), gap=3,
                       muted=(1000, 1500)),
    }


# --- Floating-point checks ----------------------------------------------------

def amplitude(signal: list[int], frequency: float) -> complex:
    """Complex amplitude of one frequency over the window: a cos(2 pi f n / RATE + phi) gives a e^{j phi}."""
    step = cmath.exp(-2j * math.pi * frequency / RATE)
    turn = cmath.exp(-2j * math.pi * frequency * SKIP / RATE)
    total = 0j
    for value in signal[SKIP:SKIP + WINDOW]:
        total += value * turn
        turn *= step
    return total * 2 / WINDOW


def decode_rds(mpx: list[int]) -> list[int]:
    """Coherent demodulation and matched filter; returns the data bits of the whole bits inside the signal."""
    offset = math.pi / 4096
    base = [value * math.sin(3 * 2 * math.pi * PILOT * n / RATE + offset) for n, value in enumerate(mpx)]
    taps = [(j, biphase_pulse(j / BIT_SAMPLES - 1.75)) for j in range(0, 4 * BIT_SAMPLES, 4)]
    decisions = []
    for first in range(0, len(mpx) - 4 * BIT_SAMPLES, BIT_SAMPLES):
        decisions.append(1 if sum(base[first + j] * w for j, w in taps) > 0 else 0)
    return [a ^ b for a, b in zip(decisions, [0] + decisions[:-1], strict=True)]


def fm_error(mpx: list[int], iq: list[tuple[int, int]], carrier: int, muted: tuple[int, int] = (0, 0)) -> float:
    """Largest difference, in radians, between the phase step of the I/Q and the one the multiplex asks for."""
    worst = 0.0
    for n in range(1, len(iq)):
        if muted[0] <= n <= muted[1]:
            continue
        step = cmath.phase(complex(*iq[n]) * complex(*iq[n - 1]).conjugate())
        wanted = 2 * math.pi * (carrier / 2**32 + mpx[n] / FULL * DEVIATION / RATE)
        worst = max(worst, abs(math.remainder(step - wanted, 2 * math.pi)))
    return worst


def check(name: str, mpx: list[int], iq: list[tuple[int, int]]) -> list[str]:
    """Problems found in the output of one scenario; an empty list means it passes."""
    scene = scenarios()[name]
    settings, muted = scene["settings"], scene.get("muted", (0, 0))
    found: list[str] = []

    def near(what: str, value: float, wanted: float, tolerance: float) -> None:
        if not abs(value - wanted) <= tolerance:
            found.append(f"{name}: {what} is {value:.2f}, wanted {wanted:.2f} +- {tolerance:.2f}")

    near("number of samples", len(mpx), len(scene["audio"]), 0)
    if found:
        return found
    near("FM phase step error (mrad)", 1000 * fm_error(mpx, iq, settings.get("carrier", 0), muted), 0, 4)
    near("largest sample beyond full scale", max(0, max(map(abs, mpx)) - FULL), 0, 0)
    if muted != (0, 0):
        near("largest I/Q while muted", max(max(abs(i), abs(q)) for i, q in iq[muted[0]:muted[1]]), 0, 0)
    audible = [value for index, value in enumerate(iq) if not muted[0] <= index < muted[1]]
    near("smallest I/Q magnitude", min(math.hypot(*value) for value in audible), FULL, 4)
    if len(mpx) < LENGTH:
        return found

    scale = AUDIO_LEVEL / FULL
    if name == "stereo":
        near("pilot level", abs(amplitude(mpx, PILOT)), PILOT_LEVEL, 0.005 * PILOT_LEVEL)
        near("pilot phase (rad, sine)", cmath.phase(amplitude(mpx, PILOT)), -math.pi / 2, 0.01)
        near("38 kHz carrier left", abs(amplitude(mpx, 2 * PILOT)), 0, 8)
        near("57 kHz carrier left", abs(amplitude(mpx, 3 * PILOT)), 0, 40)
        for frequency, level, sign in ((1_000, 0.5, 1), (3_000, 0.3, -1)):
            peak = level * FULL * scale
            near(f"M at {frequency}", abs(amplitude(mpx, frequency)), peak / 2, 0.005 * peak)
            # L - R = 0.5 sin(1k) - 0.3 sin(3k): on a subcarrier sin(2p) that is +-cos at 38 kHz -+ f.
            near(f"S below at {frequency}", amplitude(mpx, 2 * PILOT - frequency).real, sign * peak / 4, 0.01 * peak)
            near(f"S above at {frequency}", amplitude(mpx, 2 * PILOT + frequency).real, -sign * peak / 4, 0.01 * peak)
        near("gap below the pilot (17 kHz)", abs(amplitude(mpx, 17_000)), 0, 16)
        near("RDS peak budget", max(map(abs, mpx)), min(max(map(abs, mpx)), AUDIO_LEVEL + PILOT_LEVEL + RDS_LEVEL), 0)
        sent = bit_pattern()
        got = decode_rds(mpx)
        near("RDS bits decoded", len(got), 115, 4)
        near("RDS bit errors", sum(a != b for a, b in zip(got, sent, strict=False)), 0, 0)
        near("RDS peak seen", _rds_peak(mpx, scene), RDS_LEVEL, 0.05 * RDS_LEVEL)
        near("difference from the floating-point multiplex", _ideal_error(mpx, scene), 0, 40)
    if name.startswith("preemph"):
        tau = 50e-6 if name.endswith("50") else 75e-6
        for frequency in TONES:
            wanted = abs(1 + 2j * math.pi * frequency * tau)
            gain = abs(amplitude(mpx, frequency)) / (0.02 * FULL * scale)
            near(f"pre-emphasis at {frequency} Hz (dB)", 20 * math.log10(gain / wanted), 0, 0.2)
        near("pilot in mono", abs(amplitude(mpx, PILOT)), 0, 2)
        near("subcarrier in mono", abs(amplitude(mpx, 2 * PILOT - 1_000)), 0, 2)
    if name in ("limited", "unlimited"):
        near("peak", max(map(abs, mpx)), min(max(map(abs, mpx)), FULL), 0)
    if name == "limited":
        near("peak within the budget", max(0, max(map(abs, mpx)) - (AUDIO_LEVEL + PILOT_LEVEL + RDS_LEVEL)), 0, 0)
        near("pilot level under limiting", abs(amplitude(mpx, PILOT)), PILOT_LEVEL, 0.02 * PILOT_LEVEL)
    if name == "unlimited":
        near("peak at the final clamp", max(map(abs, mpx)), FULL, 0)
    return found


def _phases(n: int) -> float:
    return 2 * math.pi * PILOT * n / RATE


def _ideal(n: int, left: int, right: int, shaped: float) -> float:
    offset = math.pi / 4096     # the table holds sin(phase + half a step)
    theta = _phases(n)
    scale = AUDIO_LEVEL / FULL
    return (scale * (left + right) / 2 + scale * (left - right) / 2 * math.sin(2 * theta + offset)
            + PILOT_LEVEL * math.sin(theta + offset) + RDS_LEVEL * shaped * math.sin(3 * theta + offset))


def _ideal_rds(length: int) -> list[float]:
    """The shaped RDS baseband, peak 1, from the same data bits."""
    peak = max(sum(abs(biphase_pulse(p / 256 + age - 1.75)) for age in range(4)) for p in range(256))
    bits, encoded, symbols = bit_pattern(), 0, []
    out = []
    for n in range(length):
        if n % BIT_SAMPLES == 0:
            encoded ^= bits[(n // BIT_SAMPLES) % len(bits)]
            symbols = [1 if encoded else -1] + symbols[:3]
        position = (n % BIT_SAMPLES) / BIT_SAMPLES
        out.append(sum(s * biphase_pulse(position + age - 1.75) for age, s in enumerate(symbols)) / peak)
    return out


def _ideal_error(mpx: list[int], scene: dict) -> float:
    shaped = _ideal_rds(len(mpx))
    return max(abs(mpx[n] - _ideal(n, *scene["audio"][n], shaped[n])) for n in range(len(mpx)))


def _rds_peak(mpx: list[int], scene: dict) -> float:
    """Peak of the 57 kHz part: what is left after taking the floating-point audio and pilot away."""
    return max(abs(mpx[n] - _ideal(n, *scene["audio"][n], 0.0)) for n in range(SKIP, len(mpx)))
