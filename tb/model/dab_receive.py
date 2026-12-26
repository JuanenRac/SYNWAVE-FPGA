# =============================================================================
# SYNWAVE - tb/model/dab_receive.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""A receiver for the I/Q of the simulation, standard library only (ETSI EN 300 401 V2.1.1): OFDM demodulation, Viterbi
decoding, time de-interleaving and energy dispersal. The sub-channels are the ones the FIC describes (FIG 0/1), as a radio
finds them. It has no synchronisation: the capture starts at the null symbol and has no noise, offset or channel.
Written apart from the integer models of the transmit chain; it shares only the OFDM demodulator of dab_model.py.
"""
from __future__ import annotations

import array
import sys
from dataclasses import dataclass, field
from pathlib import Path

import dab_model
import dab_uep

CIF_BITS = 55296
FIC_BITS = 2304
FIB_BYTES = 32
DELAY = (0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15)      # table 21
GENERATORS = (0o133, 0o171, 0o145, 0o133)
# Table 13: how many bits the puncturing index PI keeps of each of the eight groups of four.
ORDER = (0, 4, 2, 6, 1, 5, 3, 7)


def puncturing(pi: int) -> list[int]:
    """The 32 puncturing bits of index pi (1..24)."""
    kept = [1] * 8
    for n in range(pi):
        kept[ORDER[n % 8]] += 1
    return [1 if place < kept[group] else 0 for group in range(8) for place in range(4)]


@dataclass(frozen=True)
class Code:
    parts: tuple[tuple[int, int], ...]      # (blocks of 128 mother bits, puncturing index)
    padding: int = 0                        # zero bits after the codeword

    @property
    def data_bits(self) -> int:
        return 32 * sum(blocks for blocks, _ in self.parts)

    @property
    def sent_bits(self) -> int:
        return 4 * sum(blocks * (8 + pi) for blocks, pi in self.parts) + 12 + self.padding

    def mask(self) -> list[int]:
        out: list[int] = []
        for blocks, pi in self.parts:
            out += puncturing(pi) * (4 * blocks)
        return out + [1, 1, 0, 0] * 6


FIC_CODE = Code(((21, 16), (3, 15)))


def equal_protection(option: int, level: int, size: int) -> Code:
    """The code of a sub-channel of `size` capacity units (tables 9, 10, 18 and 19); level is 0..3."""
    if option == 0:
        n = size // (12, 8, 6, 4)[level]
        if level == 1 and n == 1:
            return Code(((5, 13), (1, 12)))
        first = (6 * n - 3, 2 * n - 3, 6 * n - 3, 4 * n - 3)[level]
        second = (3, 4 * n + 3, 3, 2 * n + 3)[level]
        pi = ((24, 23), (14, 13), (8, 7), (3, 2))[level]
    elif option == 1:
        n = size // (27, 21, 18, 15)[level]
        first, second = 24 * n - 3, 3
        pi = ((10, 9), (6, 5), (4, 3), (2, 1))[level]
    else:
        raise ValueError(f"protection option {option} is not defined")
    return Code(((first, pi[0]), (second, pi[1])))


def parity(value: int) -> int:
    return bin(value).count("1") & 1


# For each state (the last six input bits) and input bit: the four mother bits as -1/+1.
_BRANCH = [[tuple(1 - 2 * parity(((bit << 6) | state) & g) for g in GENERATORS) for bit in (0, 1)] for state in range(64)]


def viterbi(received: list[int], code: Code) -> list[int]:
    """Hard bits (0/1) of a punctured codeword -> its data bits."""
    if len(received) != code.sent_bits:
        raise ValueError("the codeword does not have the length of its code")
    source = iter(received)
    soft = [1 - 2 * next(source) if kept else 0 for kept in code.mask()]     # 0: not sent; the padding is not read
    steps = len(soft) // 4
    low = -(10**9)
    metric = [0] + [low] * 63
    history = []
    for t in range(steps):
        a, b, c, d = soft[4 * t:4 * t + 4]
        new = [low] * 64
        back = bytearray(64)
        for state in range(64):
            start = metric[state]
            for bit in (0, 1):
                e = _BRANCH[state][bit]
                value = start + a * e[0] + b * e[1] + c * e[2] + d * e[3]
                after = (bit << 5) | (state >> 1)
                if value > new[after]:
                    new[after] = value
                    back[after] = state & 1
        metric = new
        history.append(back)
    state, bits = 0, []
    for back in reversed(history):
        bits.append(state >> 5)
        state = ((state << 1) & 63) | back[state]
    bits.reverse()
    return bits[:code.data_bits]


def dispersal(bits: list[int]) -> bytes:
    """Removes the energy dispersal (clause 10) and packs, most significant bit first."""
    stages = [1] * 9
    out = bytearray(len(bits) // 8)
    for i, bit in enumerate(bits):
        p = stages[8] ^ stages[4]
        stages = [p] + stages[:8]
        out[i // 8] |= (bit ^ p) << (7 - i % 8)
    return bytes(out)


def crc16(data: bytes) -> int:
    value = 0xFFFF
    for byte in data:
        value ^= byte << 8
        for _ in range(8):
            value = ((value << 1) ^ 0x1021 if value & 0x8000 else value << 1) & 0xFFFF
    return value ^ 0xFFFF


@dataclass(frozen=True)
class SubChannel:
    ident: int
    start: int
    option: int
    level: int
    size: int

    index: int = -1                         # of the table of unequal protection; -1 for equal protection

    @property
    def code(self) -> Code:
        if self.index < 0:
            return equal_protection(self.option, self.level, self.size)
        _, _, _, blocks, pis, padding = dab_uep.ROWS[self.index]
        return Code(tuple((n, pi) for n, pi in zip(blocks, pis, strict=True) if n), padding)


def organisation(fic: bytes) -> dict[int, SubChannel]:
    """The sub-channels FIG 0/1 describes (clause 6.2.1) in the FIBs whose CRC is right."""
    out: dict[int, SubChannel] = {}
    for at in range(0, len(fic), FIB_BYTES):
        fib = fic[at:at + FIB_BYTES]
        if crc16(fib[:30]) != int.from_bytes(fib[30:], "big"):
            continue
        i = 0
        while i < 30 and fib[i] != 0xFF:
            kind, length = fib[i] >> 5, fib[i] & 0x1F
            body = fib[i + 1:i + 1 + length]
            i += 1 + length
            if kind != 0 or not body or body[0] & 0x1F != 1:
                continue
            j = 1
            while j + 3 <= len(body):
                ident, start = body[j] >> 2, (body[j] & 3) << 8 | body[j + 1]
                if not body[j + 2] & 0x80:       # short form: an index of the table of unequal protection
                    if body[j + 2] & 0x40:
                        raise ValueError("table switch 1 is not defined")
                    index = body[j + 2] & 0x3F
                    _, level, size, *_ = dab_uep.ROWS[index]
                    out[ident] = SubChannel(ident, start, 0, level - 1, size, index)
                    j += 3
                    continue
                if j + 4 > len(body):
                    break
                out[ident] = SubChannel(ident, start, body[j + 2] >> 4 & 7, body[j + 2] >> 2 & 3,
                                        (body[j + 2] & 3) << 8 | body[j + 3])
                j += 4
    return out


@dataclass
class Capture:
    fics: list[bytes] = field(default_factory=list)                     # one per CIF, 96 bytes
    subchannels: dict[int, SubChannel] = field(default_factory=dict)
    cifs: list[dict[int, bytes]] = field(default_factory=list)          # the CIFs the capture de-interleaves in full
    worst_error: float = 0.0                                            # RMS error of the constellation, 0..1


def read_cs16(path: Path) -> list[complex]:
    words = array.array("h")
    words.frombytes(path.read_bytes())
    if sys.byteorder == "big":
        words.byteswap()
    return [complex(words[n], words[n + 1]) for n in range(0, len(words), 2)]


def receive(samples: list[complex]) -> Capture:
    return decode(dab_model.demodulate(samples[start:start + dab_model.FRAME])
                  for start in range(0, len(samples) - dab_model.FRAME + 1, dab_model.FRAME))


def decode(frames) -> Capture:
    """From the demodulated transmission frames, (bit pairs of the 75 data symbols, error of the constellation) each."""
    out = Capture()
    msc: list[list[int]] = []
    for symbols, error in frames:
        out.worst_error = max(out.worst_error, error)
        bits: list[int] = []
        for pairs in symbols:
            bits += [p & 1 for p in pairs] + [p >> 1 for p in pairs]
        for c in range(4):
            fic = dispersal(viterbi(bits[c * FIC_BITS:(c + 1) * FIC_BITS], FIC_CODE))
            out.fics.append(fic)
            out.subchannels.update(organisation(fic))
            msc.append(bits[4 * FIC_BITS + c * CIF_BITS:4 * FIC_BITS + (c + 1) * CIF_BITS])
    for r in range(len(msc) - 15):
        cif = {}
        for sub in out.subchannels.values():
            code = sub.code
            word = [msc[r + DELAY[a % 16]][a] for a in range(sub.start * 64, sub.start * 64 + code.sent_bits)]
            cif[sub.ident] = dispersal(viterbi(word, code))
        out.cifs.append(cif)
    return out
