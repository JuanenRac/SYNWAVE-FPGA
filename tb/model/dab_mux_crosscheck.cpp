// =============================================================================
// SYNWAVE - tb/model/dab_mux_crosscheck.cpp
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
// Compares the integer model of this repository with the floating-point reference model of SYNWAVE-MUX, written apart:
// coded bits and time interleaving bit for bit, the samples within two units of the 16-bit output.
// Needs the headers of SYNWAVE-MUX on the include path.
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

#include "dab_chain_model.hpp"
#include "dab_scenario.hpp"
#include "synwave/ofdm.hpp"

namespace ours = synwave::fpga::dab;
namespace mux = synwave::mux;

static void require(bool good, const char* what) {
    if (!good) {
        std::fprintf(stderr, "CROSSCHECK=FAIL %s\n", what);
        std::exit(1);
    }
}

int main() {
    ours::Random random;
    random.state = 99;
    unsigned coded_cases = 0;
    for (unsigned level = 0; level < 4; ++level) {
        for (unsigned n = 1; n <= 216; ++n) {
            const ours::Profile a = ours::profile(ours::kEepA, level, n);
            if (a.supported) {
                const auto data = random.bytes(a.input_bytes());
                require(ours::code(data, a) == mux::dab::code_sub_channel(data, level + 1, mux::fic::Protection::EepA), "set A");
                ++coded_cases;
            }
            const ours::Profile b = ours::profile(ours::kEepB, level, n);
            if (b.supported) {
                const auto data = random.bytes(b.input_bytes());
                require(ours::code(data, b) == mux::dab::code_sub_channel(data, level + 1, mux::fic::Protection::EepB), "set B");
                ++coded_cases;
            }
        }
    }
    for (const ours::UepRow& row : ours::kUepRows) {
        const ours::Profile p = ours::profile(ours::kUep, row.level - 1, row.rate / 8);
        const auto data = random.bytes(p.input_bytes());
        require(ours::code(data, p) == mux::dab::code_sub_channel(data, row.level, mux::fic::Protection::Uep), "unequal");
        ++coded_cases;
    }
    const auto fibs = random.bytes(96);
    require(ours::code(fibs, ours::profile(ours::kFic, 0, 0)) == mux::dab::code_fic(fibs), "FIC");

    ours::Random source;  // the same ensemble the testbench sends
    ours::Interleaver interleaver;
    const ours::Ofdm ofdm;
    mux::dab::Modulator reference;
    const double scale = 128.0 * std::sqrt(static_cast<double>(ours::kCarriers));
    double worst = 0.0;
    unsigned count = 0;
    for (unsigned t = 0; t < ours::kTransmissionFrames; ++t) {
        const auto cifs = ours::scenario_frame(source);
        std::vector<mux::dab::Sample> samples;
        for (std::size_t c = 0; c < ours::kCifsPerFrame; ++c) {
            mux::dab::LogicalFrame frame;
            frame.count = count;
            frame.frame_phase = count % 8;
            ++count;
            frame.fic = cifs[c].fic;
            unsigned id = 0;
            for (const ours::SubChannel& s : cifs[c].streams) {
                const auto protection = s.kind == ours::kUep    ? mux::fic::Protection::Uep
                                        : s.kind == ours::kEepB ? mux::fic::Protection::EepB
                                                                : mux::fic::Protection::EepA;
                mux::dab::Stream stream;
                stream.scid = id++;
                stream.sad = s.sad;
                stream.tpl = mux::dab::tpl_of(protection, s.level + 1);
                stream.data = s.data;
                frame.streams.push_back(stream);
            }
            const auto result = reference.push(frame, samples);
            require(result == (c == 3 ? mux::dab::ModulatorResult::Complete : mux::dab::ModulatorResult::Pending),
                    "the reference did not take a logical frame");
        }
        const auto mine = ofdm.modulate(ours::frame_bits(cifs, interleaver));
        require(mine.size() == samples.size(), "frame length");
        for (std::size_t i = 0; i < mine.size(); ++i) {
            const double di = std::fabs(mine[i].i - scale * samples[i].real());
            const double dq = std::fabs(mine[i].q - scale * samples[i].imag());
            worst = std::max(worst, std::max(di, dq));
        }
    }
    require(worst <= 2.0, "samples differ by more than two units");
    std::printf("%u coded sub-channels bit for bit, %u transmission frames, largest sample difference %.2f units\n",
                coded_cases + 1, ours::kTransmissionFrames, worst);
    std::puts("CROSSCHECK=PASS");
    return 0;
}
