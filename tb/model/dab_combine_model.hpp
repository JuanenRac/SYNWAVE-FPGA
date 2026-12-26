// =============================================================================
// SYNWAVE - tb/model/dab_combine_model.hpp
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
// Integer host model of rtl/synwave_dab_combine.sv: interpolation by 6, one oscillator per channel and the sum of
// output_model.hpp. It reads the two tables of rtl/ (tb/model/test_models.py checks them).
#pragma once

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "output_model.hpp"

namespace synwave::fpga::combine {

constexpr std::size_t kChannels = out::kCarriers;
constexpr std::size_t kFactor = 6, kTaps = 16;

inline std::vector<std::int32_t> read_table(const std::string& path, unsigned width, std::size_t count) {
    std::FILE* f = std::fopen(path.c_str(), "rb");
    std::vector<std::int32_t> values;
    char line[256];
    while (f != nullptr && std::fgets(line, sizeof line, f) != nullptr) {
        if (line[0] == '/' || line[0] == '\n') continue;
        std::int32_t v = static_cast<std::int32_t>(std::strtoul(line, nullptr, 16));
        if (v & (1 << (width - 1))) v -= 1 << width;
        values.push_back(v);
    }
    if (f != nullptr) std::fclose(f);
    if (values.size() != count) {
        std::fprintf(stderr, "MODEL=FAIL table %s\n", path.c_str());
        std::exit(1);
    }
    return values;
}

struct Controls {
    std::array<std::uint32_t, kChannels> gain{};
    std::array<std::uint64_t, kChannels> phase_inc{};  // 48 bits
    std::uint32_t sum_gain = 0;
    unsigned enable = 0;
    bool run = false, safe = true;
};

// A frequency offset as a fraction of the output rate times 2^48, rounded, as a 48-bit two's complement word.
inline std::uint64_t phase_word(long long offset_hz, long long rate_hz = 12288000) {
    const long double turns = static_cast<long double>(offset_hz) / static_cast<long double>(rate_hz);
    const long long word = static_cast<long long>(turns * 281474976710656.0L + (turns < 0 ? -0.5L : 0.5L));
    return static_cast<std::uint64_t>(word) & 0xFFFFFFFFFFFFULL;
}

class Combine {
public:
    out::Sum sum;
    std::uint32_t limited = 0, clipped = 0;

    Combine()
        : coefficient_(read_table("rtl/synwave_dab_interp6.hex", 18, kFactor * kTaps)),
          quarter_(read_table("rtl/synwave_sine_table.hex", 16, 1024)) {}

    // True when the next output takes a new sample of every enabled channel.
    bool first() const { return step_ == 0; }

    // One output sample; `i` and `q` are read only when first() is true.
    void next(const Controls& c, const std::array<std::int16_t, kChannels>& i, const std::array<std::int16_t, kChannels>& q) {
        out::SumInput in;
        for (std::size_t n = 0; n < kChannels; ++n) {
            if (step_ == 0) {
                for (std::size_t t = kTaps - 1; t > 0; --t) {
                    history_i_[n][t] = history_i_[n][t - 1];
                    history_q_[n][t] = history_q_[n][t - 1];
                }
                const bool on = (c.enable >> n) & 1U;
                history_i_[n][0] = on ? i[n] : 0;
                history_q_[n][0] = on ? q[n] : 0;
            }
            std::int64_t acc_i = 32768, acc_q = 32768;
            for (std::size_t t = 0; t < kTaps; ++t) {
                const std::int64_t h = coefficient_[t * kFactor + step_];
                acc_i += static_cast<std::int64_t>(history_i_[n][t]) * h;
                acc_q += static_cast<std::int64_t>(history_q_[n][t]) * h;
            }
            acc_i >>= 16;
            acc_q >>= 16;
            if (over(acc_i) || over(acc_q)) ++limited;
            const std::int64_t yi = clamp16(acc_i), yq = clamp16(acc_q);
            const unsigned angle = static_cast<unsigned>(phase_[n] >> 36) & 0xFFFU;
            const std::int64_t cosine = sine(angle + 1024), sin_value = sine(angle);
            const std::int64_t mi = (yi * cosine - yq * sin_value + 16384) >> 15;
            const std::int64_t mq = (yi * sin_value + yq * cosine + 16384) >> 15;
            if (over(mi) || over(mq)) ++limited;
            in.i[n] = clamp16(mi);
            in.q[n] = clamp16(mq);
            in.gain[n] = c.gain[n];
            phase_[n] = (phase_[n] + c.phase_inc[n]) & 0xFFFFFFFFFFFFULL;
        }
        step_ = (step_ + 1) % kFactor;
        in.sum_gain = c.sum_gain;
        in.run = c.run;
        in.safe = c.safe;
        sum.step(in);
        clipped += sum.clipped;
    }

private:
    static bool over(std::int64_t x) { return x > 32767 || x < -32767; }
    static std::int16_t clamp16(std::int64_t x) { return static_cast<std::int16_t>(std::clamp<std::int64_t>(x, -32767, 32767)); }

    std::int64_t sine(unsigned p) const {
        const unsigned index = (p & 1024U) ? 1023U - (p & 1023U) : (p & 1023U);
        return (p & 2048U) ? -quarter_[index] : quarter_[index];
    }

    std::vector<std::int32_t> coefficient_, quarter_;
    std::int16_t history_i_[kChannels][kTaps] = {}, history_q_[kChannels][kTaps] = {};
    std::uint64_t phase_[kChannels] = {};
    std::size_t step_ = 0;
};

}  // namespace synwave::fpga::combine
