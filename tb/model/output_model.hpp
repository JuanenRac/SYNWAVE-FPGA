// =============================================================================
// SYNWAVE - tb/model/output_model.hpp
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
// Integer host models of the output blocks: the sum of the carriers with its ramp and mute (rtl/synwave_carrier_sum.sv)
// and the JESD204B transmit framing (rtl/synwave_jesd_tx.sv). The link has L = 3, M = 2, F = 4, S = 3, K = 32, N = N' = 16,
// Subclass 1 and scrambling.
#pragma once

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>

namespace synwave::fpga::out {

constexpr std::size_t kCarriers = 4;        // inputs of the sum in the testbench
constexpr std::int64_t kUnity = 1 << 17;    // gain 1.0
constexpr std::int64_t kRampUp = 700, kRampDown = 1900;  // steps per sample, the values of the testbench

struct SumInput {
    std::array<std::int16_t, kCarriers> i{}, q{};
    std::array<std::uint32_t, kCarriers> gain{};
    std::uint32_t sum_gain = 0;
    bool run = false, safe = true;
};

class Sum {
public:
    std::int16_t i = 0, q = 0;
    bool clipped = false;

    void step(const SumInput& in) {
        clipped = false;
        if (!in.safe) {
            ramp_ = 0;
            blocked_ = true;
            i = q = 0;
            return;
        }
        std::int64_t acc_i = 0, acc_q = 0;
        for (std::size_t c = 0; c < kCarriers; ++c) {
            const std::int64_t g = std::min<std::int64_t>(in.gain[c], kUnity);
            acc_i += in.i[c] * g;
            acc_q += in.q[c] * g;
        }
        const std::int64_t mixed_i = (acc_i + (kUnity >> 1)) >> 17, mixed_q = (acc_q + (kUnity >> 1)) >> 17;
        if (blocked_) {
            i = q = 0;
            if (!in.run) blocked_ = false;
            return;
        }
        i = saturate((mixed_i * ramp_ + (kUnity >> 1)) >> 17);
        q = saturate((mixed_q * ramp_ + (kUnity >> 1)) >> 17);
        const std::int64_t target = in.run ? std::min<std::int64_t>(in.sum_gain, kUnity) : 0;
        if (ramp_ < target) {
            ramp_ = std::min(ramp_ + kRampUp, target);
        } else {
            ramp_ = std::max(ramp_ - kRampDown, target);
        }
    }

private:
    std::int16_t saturate(std::int64_t x) {
        if (x > 32767 || x < -32767) clipped = true;
        return static_cast<std::int16_t>(std::clamp<std::int64_t>(x, -32767, 32767));
    }
    std::int64_t ramp_ = 0;
    bool blocked_ = true;
};

// One clock of one JESD lane: four octets, the first in bits 7..0, and one K flag for each.
struct LaneWord {
    std::uint32_t data = 0;
    unsigned k = 0;
    void put(unsigned at, unsigned octet, bool control) {
        data |= static_cast<std::uint32_t>(octet & 0xFF) << (8 * at);
        k |= static_cast<unsigned>(control) << at;
    }
};
using LinkWord = std::array<LaneWord, 3>;

// Clock c (0..127) of the initial lane alignment sequence: four multiframes of 32 clocks.
inline LinkWord ilas(unsigned c) {
    LinkWord out{};
    for (unsigned lane = 0; lane < 3; ++lane) {
        // DID, ADJCNT|BID, ADJDIR|PHADJ|LID, SCR|L-1, F-1, K-1, M-1, CS|N-1, SUBCLASSV|N'-1, JESDV|S-1, HD|CF, RES1, RES2, FCHK
        const unsigned config[14] = {0, 0, lane, 0x82, 3, 31, 1, 0x0F, 0x2F, 0x22, 0, 0, 0,
                                     (lane + 1 + 2 + 3 + 31 + 1 + 15 + 1 + 15 + 1 + 2) & 0xFF};
        for (unsigned b = 0; b < 4; ++b) {
            const unsigned multiframe = c / 32, octet = 4 * (c % 32) + b;
            if (octet == 0) out[lane].put(b, 0x1C, true);                                   // /R/
            else if (octet == 127) out[lane].put(b, 0x7C, true);                            // /A/
            else if (multiframe == 1 && octet == 1) out[lane].put(b, 0x9C, true);           // /Q/
            else if (multiframe == 1 && octet < 16) out[lane].put(b, config[octet - 2], false);
            else out[lane].put(b, multiframe * 128 + octet, false);
        }
    }
    return out;
}

// The data phase: transport mapping, scrambler 1 + x^14 + x^15 (per lane, most significant bit first) and the alignment
// characters that replace a last octet of a frame equal to them.
class JesdData {
public:
    JesdData() { state_.fill(0x7F80); }

    // Three samples of I and three of Q; lmfc is the clock inside the multiframe, 0..31.
    LinkWord step(const std::array<std::int16_t, 3>& i, const std::array<std::int16_t, 3>& q, unsigned lmfc) {
        const std::int16_t samples[3][2] = {{i[0], i[1]}, {i[2], q[0]}, {q[1], q[2]}};
        LinkWord out{};
        for (unsigned lane = 0; lane < 3; ++lane) {
            for (unsigned b = 0; b < 4; ++b) {
                const unsigned sample = static_cast<std::uint16_t>(samples[lane][b / 2]);
                const unsigned plain = (b % 2 == 0) ? sample >> 8 : sample & 0xFF;
                unsigned scrambled = 0;
                for (int bit = 7; bit >= 0; --bit) {
                    const unsigned s = ((plain >> bit) ^ (state_[lane] >> 13) ^ (state_[lane] >> 14)) & 1U;
                    state_[lane] = ((state_[lane] << 1) | s) & 0x7FFF;
                    scrambled |= s << bit;
                }
                const bool control = b == 3 && scrambled == (lmfc == 31 ? 0x7CU : 0xFCU);
                out[lane].put(b, scrambled, control);
            }
        }
        return out;
    }

private:
    std::array<unsigned, 3> state_{};
};

}  // namespace synwave::fpga::out
