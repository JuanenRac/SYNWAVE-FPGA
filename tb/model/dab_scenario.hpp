// =============================================================================
// SYNWAVE - tb/model/dab_scenario.hpp
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
// The made-up ensemble the testbench of the chain sends: six sub-channels (one with unequal protection) that keep their place, with random bytes from a
// fixed seed. Nothing in it is a real service.
#pragma once

#include <array>
#include <cstdint>

#include "dab_chain_model.hpp"

namespace synwave::fpga::dab {

constexpr unsigned kTransmissionFrames = 5;  // 20 CIFs: the time interleaving is full from the sixteenth on

struct Random {
    std::uint32_t state = 300401;
    std::uint32_t next() {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        return state;
    }
    Bytes bytes(std::size_t n) {
        Bytes out(n);
        for (auto& b : out) b = static_cast<std::uint8_t>(next() >> 8);
        return out;
    }
};

inline std::array<Cif, kCifsPerFrame> scenario_frame(Random& random) {
    // kind, level (0..3), n, start address in capacity units
    const unsigned layout[6][4] = {{kEepA, 2, 8, 0},       // 64 kbit/s 3-A, 48 CU
                                   {kEepA, 0, 1, 100},     // 8 kbit/s 1-A, 12 CU
                                   {kEepB, 1, 3, 200},     // 96 kbit/s 2-B, 63 CU
                                   {kEepA, 3, 100, 300},   // 800 kbit/s 4-A, 400 CU
                                   {kEepA, 1, 1, 856},    // 8 kbit/s 2-A, the last 8 CU
                                   {kUep, 2, 6, 700}};    // 48 kbit/s unequal level 3, 35 CU, 4 padding bits
    std::array<Cif, kCifsPerFrame> out;
    for (Cif& cif : out) {
        cif.fic = random.bytes(96);
        for (const auto& s : layout) {
            const Profile p = profile(s[0], s[1], s[2]);
            cif.streams.push_back(SubChannel{s[0], s[1], s[2], s[3], random.bytes(p.input_bytes())});
        }
    }
    return out;
}

}  // namespace synwave::fpga::dab
