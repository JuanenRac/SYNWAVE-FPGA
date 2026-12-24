// =============================================================================
// SYNWAVE - tb/model/dab_chain_model.hpp
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
// Integer host model of the DAB transmission mode I chain (ETSI EN 300 401), stage by stage, the twin of the logic in rtl/:
// energy dispersal, punctured convolutional code (equal and unequal protection), time interleaving, assembly of the
// transmission frame and the fixed-point OFDM modulator. Every stage gives the same bits the logic has to give.
#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

#include "dab_uep_table.hpp"

namespace synwave::fpga::dab {

using Bits = std::vector<std::uint8_t>;  // one bit in each byte
using Bytes = std::vector<std::uint8_t>;

constexpr std::size_t kCarriers = 1536;
constexpr std::size_t kFftSize = 2048;
constexpr std::size_t kGuard = 504;
constexpr std::size_t kNull = 2656;
constexpr std::size_t kSymbols = 76;
constexpr std::size_t kFrameSamples = kNull + kSymbols * (kFftSize + kGuard);
constexpr std::size_t kCuBits = 64;
constexpr std::size_t kCapacityUnits = 864;
constexpr std::size_t kCifBits = kCapacityUnits * kCuBits;
constexpr std::size_t kFicBits = 2304;
constexpr std::size_t kCifsPerFrame = 4;
constexpr std::size_t kSymbolBits = 2 * kCarriers;
constexpr std::size_t kFrameBits = kCifsPerFrame * (kFicBits + kCifBits);  // 230 400 = 75 symbols

enum Kind : unsigned { kFic = 0, kEepA = 1, kEepB = 2, kUep = 3 };

struct Profile {
    bool supported = false;
    unsigned l1 = 0, l2 = 0, pi1 = 0, pi2 = 0;
    unsigned l3 = 0, l4 = 0, pi3 = 0, pi4 = 0, padding = 0;  // unequal protection only
    unsigned input_bytes() const { return (l1 + l2 + l3 + l4) * 4; }
    unsigned output_bits() const {
        return l1 * 4 * (8 + pi1) + l2 * 4 * (8 + pi2) + l3 * 4 * (8 + pi3) + l4 * 4 * (8 + pi4) + 12 + padding;
    }
};

// level is 0..3 for levels 1 to 4 (0..4 for levels 1 to 5 of unequal protection); n is the bit rate divided by 8 kbit/s
// (set A and unequal protection) or by 32 kbit/s (set B).
inline Profile profile(unsigned kind, unsigned level, unsigned n) {
    Profile p;
    if (kind == kFic) {
        p = Profile{true, 21, 3, 16, 15};
    } else if (kind == kEepA && n >= 1 && n <= 216 && level <= 3) {
        if (level == 0) p = Profile{true, 6 * n - 3, 3, 24, 23};
        if (level == 1) p = n == 1 ? Profile{true, 5, 1, 13, 12} : Profile{true, 2 * n - 3, 4 * n + 3, 14, 13};
        if (level == 2) p = Profile{true, 6 * n - 3, 3, 8, 7};
        if (level == 3) p = Profile{true, 4 * n - 3, 2 * n + 3, 3, 2};
    } else if (kind == kEepB && n >= 1 && n <= 57 && level <= 3) {
        const unsigned first[4] = {10, 6, 4, 2};
        p = Profile{true, 24 * n - 3, 3, first[level], first[level] - 1};
    } else if (kind == kUep) {
        for (const UepRow& r : kUepRows) {
            if (r.rate == n * 8 && r.level == level + 1) {
                p = Profile{true, r.l[0], r.l[1], r.pi[0], r.pi[1], r.l[2], r.l[3], r.pi[2], r.pi[3], r.padding};
            }
        }
    }
    if (p.supported && p.output_bits() > kCifBits) p = Profile();  // it does not fit in a CIF
    return p;
}

// x^9 + x^5 + 1, all stages one at the start (clause 10.1).
struct Prbs {
    unsigned stages = 0x1FF;
    unsigned next() {
        const unsigned bit = ((stages >> 8) ^ (stages >> 4)) & 1U;
        stages = ((stages << 1) | bit) & 0x1FFU;
        return bit;
    }
};

// Dispersal, mother code (octal 133, 171, 145, 133; clause 11) and puncturing. `in` is whole bytes, first bit first.
inline Bits code(const Bytes& in, const Profile& p) {
    const unsigned generators[4] = {0133, 0171, 0145, 0133};
    Bits out;
    out.reserve(p.output_bits());
    Prbs dispersal;
    unsigned window = 0;
    const std::size_t data = in.size() * 8;
    for (std::size_t i = 0; i < data + 6; ++i) {
        const unsigned bit = i < data ? (((in[i / 8] >> (7 - i % 8)) & 1U) ^ dispersal.next()) : 0U;
        window = (window >> 1) | (bit << 6);
        // How many of the four mother bits are kept: the puncturing vectors of table 13, written as a rule.
        unsigned kept = 2;  // the tail, 1100
        if (i < data) {
            const std::size_t block = i / 32;
            const unsigned pi = block < p.l1 ? p.pi1 : block < p.l1 + p.l2 ? p.pi2 : block < p.l1 + p.l2 + p.l3 ? p.pi3 : p.pi4;
            const unsigned group = i % 8;
            const unsigned rank = ((group & 1U) << 2) | (group & 2U) | (group >> 2);
            kept = 1 + pi / 8 + (rank < pi % 8 ? 1 : 0);
        }
        for (unsigned j = 0; j < kept; ++j) {
            unsigned v = window & generators[j], parity = 0;
            for (; v != 0; v >>= 1) parity ^= v & 1U;
            out.push_back(static_cast<std::uint8_t>(parity));
        }
    }
    out.insert(out.end(), p.padding, 0);
    return out;
}

// Time interleaving over the whole CIF (clause 12, table 21): a bit at CIF address a comes out d(a mod 16) CIFs later.
// Every sub-channel starts on a multiple of 64 bits, so a mod 16 is the position inside its codeword mod 16.
class Interleaver {
public:
    Interleaver() : memory_(16, Bits(kCifBits, 0)) {}
    unsigned step(std::size_t address, unsigned bit) {
        static constexpr unsigned delay[16] = {0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15};
        const unsigned d = delay[address % 16];
        memory_[slot_][address] = static_cast<std::uint8_t>(bit);
        if (d == 0) return bit;
        return d <= filled_ ? memory_[(slot_ + 16 - d) % 16][address] : 0;
    }
    void next_cif() {
        slot_ = (slot_ + 1) % 16;
        if (filled_ < 15) ++filled_;
    }

private:
    std::vector<Bits> memory_;
    unsigned slot_ = 0, filled_ = 0;
};

struct SubChannel {
    unsigned kind = kEepA, level = 0, n = 1, sad = 0;
    Bytes data;
};

struct Cif {
    Bytes fic;  // 96 bytes
    std::vector<SubChannel> streams;
};

// The 230 400 bits of a transmission frame: four FIC codewords, then four CIFs with PRBS in the unused capacity units.
inline Bits frame_bits(const std::array<Cif, kCifsPerFrame>& cifs, Interleaver& interleaver) {
    Bits out(kFrameBits, 0);
    for (std::size_t c = 0; c < kCifsPerFrame; ++c) {
        const Bits fic = code(cifs[c].fic, profile(kFic, 0, 0));
        std::copy(fic.begin(), fic.end(), out.begin() + static_cast<std::ptrdiff_t>(c * kFicBits));
        const std::size_t base = kCifsPerFrame * kFicBits + c * kCifBits;
        Prbs padding;
        for (std::size_t a = 0; a < kCifBits; ++a) out[base + a] = static_cast<std::uint8_t>(padding.next());
        for (const SubChannel& s : cifs[c].streams) {
            const Bits coded = code(s.data, profile(s.kind, s.level, s.n));
            for (std::size_t k = 0; k < coded.size(); ++k) {
                const std::size_t a = s.sad * kCuBits + k;
                out[base + a] = static_cast<std::uint8_t>(interleaver.step(a, coded[k]));
            }
        }
        interleaver.next_cif();
    }
    return out;
}

// The pair of bits n of data symbol s (0..74): bit 0 is p(n), bit 1 is p(n + 1536).
inline unsigned pair_of(const Bits& frame, std::size_t s, std::size_t n) {
    return frame[s * kSymbolBits + n] | (frame[s * kSymbolBits + kCarriers + n] << 1);
}

// Phase of the phase reference symbol by FFT bin, in quarters of a turn (tables 23 and 24).
inline std::array<unsigned, kFftSize> phase_reference_bins() {
    static constexpr unsigned h[4][16] = {{0, 2, 0, 0, 0, 0, 1, 1, 2, 0, 0, 0, 2, 2, 1, 1},
                                          {0, 3, 2, 3, 0, 1, 3, 0, 2, 1, 2, 3, 2, 3, 3, 0},
                                          {0, 0, 0, 2, 0, 2, 1, 3, 2, 2, 0, 2, 2, 0, 1, 3},
                                          {0, 1, 2, 1, 0, 3, 3, 2, 2, 3, 2, 1, 2, 1, 3, 2}};
    static constexpr unsigned row[48] = {0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3,
                                         0, 3, 2, 1, 0, 3, 2, 1, 0, 3, 2, 1, 0, 3, 2, 1, 0, 3, 2, 1, 0, 3, 2, 1};
    static constexpr unsigned shift[48] = {1, 2, 0, 1, 3, 2, 2, 3, 2, 1, 2, 3, 1, 2, 3, 3, 2, 2, 2, 1, 1, 3, 1, 2,
                                           3, 1, 1, 1, 2, 2, 1, 0, 2, 2, 3, 3, 0, 2, 1, 3, 3, 3, 3, 0, 3, 0, 1, 1};
    std::array<unsigned, kFftSize> out{};
    for (int block = 0; block < 48; ++block) {
        const int first = block < 24 ? -768 + 32 * block : 1 + 32 * (block - 24);
        for (int j = 0; j < 32; ++j) {
            const int k = first + j;
            out[static_cast<std::size_t>(k < 0 ? k + static_cast<int>(kFftSize) : k)] = (h[row[block]][j % 16] + shift[block]) % 4;
        }
    }
    return out;
}

// FFT bin of QPSK symbol n: the frequency interleaver (clause 14.6).
inline std::array<std::size_t, kCarriers> interleaved_bins() {
    std::array<std::size_t, kCarriers> out{};
    unsigned value = 0;
    std::size_t n = 0;
    for (std::size_t i = 0; i < kFftSize; ++i) {
        if (value >= 256 && value <= 1792 && value != 1024) out[n++] = (value + 1024) % kFftSize;
        value = (13 * value + 511) % kFftSize;
    }
    return out;
}

struct Iq {
    std::int16_t i = 0, q = 0;
};

// The arithmetic of rtl/synwave_dab_ofdm.sv: phases in eighths of a turn, radix-2 inverse FFT with 28-bit words and Q1.16
// twiddles, rounding, a shift of 8 and saturation.
class Ofdm {
public:
    Ofdm() : bins_(interleaved_bins()) {
        const double step = 2.0 * 3.14159265358979323846 / static_cast<double>(kFftSize);
        for (std::size_t n = 0; n < kFftSize / 2; ++n) {
            cos_[n] = std::llround(std::cos(step * static_cast<double>(n)) * 65536.0);
            sin_[n] = std::llround(std::sin(step * static_cast<double>(n)) * 65536.0);
        }
    }

    std::vector<Iq> modulate(const Bits& frame) const {
        std::vector<Iq> out(kFrameSamples);
        std::array<unsigned, kFftSize> carrier{};
        const auto reference = phase_reference_bins();
        for (std::size_t m = 0; m < kFftSize; ++m) carrier[m] = reference[m] * 2;
        std::size_t at = kNull;
        std::vector<std::int64_t> re(kFftSize), im(kFftSize);
        for (std::size_t l = 0; l < kSymbols; ++l) {
            if (l > 0) {
                for (std::size_t n = 0; n < kCarriers; ++n) {
                    static constexpr unsigned turn[4] = {1, 3, 7, 5};  // index: {p(n + 1536), p(n)}
                    carrier[bins_[n]] = (carrier[bins_[n]] + turn[pair_of(frame, l - 1, n)]) % 8;
                }
            }
            for (std::size_t m = 0; m < kFftSize; ++m) {
                const bool used = (m >= 1 && m <= 768) || m >= 1280;
                std::size_t r = 0;
                for (unsigned b = 0; b < 11; ++b) r |= ((m >> b) & 1U) << (10 - b);
                re[r] = used ? point(carrier[m]) : 0;
                im[r] = used ? point((carrier[m] + 6) % 8) : 0;
            }
            for (std::size_t span = 1, stride = kFftSize / 2; span < kFftSize; span *= 2, stride /= 2) {
                for (std::size_t start = 0; start < kFftSize; start += 2 * span) {
                    for (std::size_t j = 0; j < span; ++j) {
                        const std::size_t a = start + j, b = a + span;
                        const std::int64_t wr = cos_[j * stride], wi = sin_[j * stride];
                        const std::int64_t tr = (re[b] * wr - im[b] * wi + 32768) >> 16;
                        const std::int64_t ti = (re[b] * wi + im[b] * wr + 32768) >> 16;
                        re[b] = re[a] - tr;
                        im[b] = im[a] - ti;
                        re[a] += tr;
                        im[a] += ti;
                    }
                }
            }
            for (std::size_t t = 0; t < kGuard + kFftSize; ++t) {
                const std::size_t m = (t + kFftSize - kGuard) % kFftSize;
                out[at++] = Iq{scale(re[m]), scale(im[m])};
            }
        }
        return out;
    }

private:
    static std::int64_t point(unsigned p) {
        static constexpr std::int64_t value[8] = {32768, 23170, 0, -23170, -32768, -23170, 0, 23170};
        return value[p];
    }
    static std::int16_t scale(std::int64_t x) {
        const std::int64_t rounded = (x + 128) >> 8;
        return static_cast<std::int16_t>(std::clamp<std::int64_t>(rounded, -32767, 32767));
    }
    std::array<std::size_t, kCarriers> bins_;
    std::array<std::int64_t, kFftSize / 2> cos_{}, sin_{};
};

}  // namespace synwave::fpga::dab
