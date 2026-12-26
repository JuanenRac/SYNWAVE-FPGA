// =============================================================================
// SYNWAVE - tb/model/dab_mux4_composite.cpp
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
// Applies the integer model of the combiner to the I/Q of the four ensembles the testbench of synwave_dab_mux4 took
// (ch0.cs16 to ch3.cs16), with its controls, and writes model.cs16. Run from the repository root.
//   dab_mux4_composite <directory>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "dab_combine_model.hpp"

using namespace synwave::fpga;

namespace {

std::vector<std::int16_t> read_words(const std::string& path) {
    std::FILE* f = std::fopen(path.c_str(), "rb");
    std::vector<std::int16_t> out;
    int low = 0;
    while (f != nullptr && (low = std::fgetc(f)) != EOF) {
        const int high = std::fgetc(f);
        out.push_back(static_cast<std::int16_t>(static_cast<std::uint16_t>(low | (high << 8))));
    }
    if (f != nullptr) std::fclose(f);
    if (out.empty()) {
        std::fprintf(stderr, "MODEL=FAIL %s\n", path.c_str());
        std::exit(1);
    }
    return out;
}

}  // namespace

int main(int argc, char** argv) {
    if (argc != 2) return 2;
    const std::string dir = argv[1];
    std::vector<std::int16_t> base[combine::kChannels];
    for (std::size_t c = 0; c < combine::kChannels; ++c) base[c] = read_words(dir + "/ch" + std::to_string(c) + ".cs16");
    const std::size_t samples = base[0].size() / 2;
    for (const auto& b : base) {
        if (b.size() / 2 != samples) {
            std::fprintf(stderr, "MODEL=FAIL the ensembles differ in length\n");
            return 1;
        }
    }
    combine::Combine model;
    model.sum.step(out::SumInput{});  // `run` low out of reset, as in the testbench
    combine::Controls controls;
    const long long offsets[4] = {-2568000, -856000, 856000, 2568000};
    for (std::size_t c = 0; c < combine::kChannels; ++c) {
        controls.gain[c] = 65536;
        controls.phase_inc[c] = combine::phase_word(offsets[c]);
    }
    controls.sum_gain = 131072;
    controls.enable = 0xF;
    controls.run = true;
    std::FILE* f = std::fopen((dir + "/model.cs16").c_str(), "wb");
    if (f == nullptr) return 1;
    std::array<std::int16_t, combine::kChannels> i{}, q{};
    for (std::size_t n = 0; n < samples * combine::kFactor; ++n) {
        if (model.first()) {
            for (std::size_t c = 0; c < combine::kChannels; ++c) {
                i[c] = base[c][2 * (n / combine::kFactor)];
                q[c] = base[c][2 * (n / combine::kFactor) + 1];
            }
        }
        model.next(controls, i, q);
        for (const std::int16_t v : {model.sum.i, model.sum.q}) {
            std::fputc(static_cast<std::uint16_t>(v) & 0xFF, f);
            std::fputc(static_cast<std::uint16_t>(v) >> 8, f);
        }
    }
    std::fclose(f);
    if (model.clipped != 0 || model.limited != 0) {
        std::fprintf(stderr, "MODEL=FAIL the model saturates\n");
        return 1;
    }
    std::puts("MODEL=PASS");
    return 0;
}
