// =============================================================================
// SYNWAVE - tb/model/dab_eti_model.hpp
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
// Writes the ETI(NI) frames (ETSI ETS 300 799, mode I) that carry the CIFs of the host model, and the two made-up streams the
// testbench of the demultiplexer sends: a clean one and one with faults.
#pragma once

#include <algorithm>
#include <array>
#include <cstdint>

#include "dab_chain_model.hpp"
#include "dab_scenario.hpp"

namespace synwave::fpga::dab {

constexpr std::size_t kEtiBytes = 6144;

inline std::uint16_t eti_crc(const std::uint8_t* data, std::size_t size) {
    std::uint16_t crc = 0xFFFF;
    for (std::size_t i = 0; i < size; ++i) {
        crc = static_cast<std::uint16_t>(crc ^ (data[i] << 8));
        for (int b = 0; b < 8; ++b) crc = static_cast<std::uint16_t>((crc & 0x8000) ? (crc << 1) ^ 0x1021 : crc << 1);
    }
    return static_cast<std::uint16_t>(~crc);
}

// Protection field of a sub-channel: long form for sets A and B; short form for unequal protection (table switch 0).
inline unsigned eti_tpl(const SubChannel& s) {
    if (s.kind == kEepA) return 0x20U | s.level;
    if (s.kind == kEepB) return 0x24U | s.level;
    return 0x10U | s.level;
}

// Frame `index` of a multiplex: FCT counts modulo 250, FP modulo 8. The length of every sub-channel is a multiple of 8 bytes.
inline Bytes eti_frame(const Cif& cif, unsigned index) {
    Bytes f(kEtiBytes, 0x55);
    const std::size_t streams = cif.streams.size();
    std::size_t size = cif.fic.size();
    for (const SubChannel& s : cif.streams) size += s.data.size();
    const unsigned words = static_cast<unsigned>(streams + 1 + size / 4);
    f[0] = 0xFF;  // no error
    const std::uint32_t sync = (index % 2) ? 0xF8C549U : 0x073AB6U;
    f[1] = static_cast<std::uint8_t>(sync >> 16);
    f[2] = static_cast<std::uint8_t>(sync >> 8);
    f[3] = static_cast<std::uint8_t>(sync);
    f[4] = static_cast<std::uint8_t>(index % 250);
    f[5] = static_cast<std::uint8_t>(0x80U | streams);
    f[6] = static_cast<std::uint8_t>(((index % 8) << 5) | (1U << 3) | (words >> 8));
    f[7] = static_cast<std::uint8_t>(words);
    std::size_t at = 8;
    for (std::size_t i = 0; i < streams; ++i) {
        const SubChannel& s = cif.streams[i];
        const unsigned stl = static_cast<unsigned>(s.data.size() / 8);
        f[at++] = static_cast<std::uint8_t>((i << 2) | (s.sad >> 8));
        f[at++] = static_cast<std::uint8_t>(s.sad);
        f[at++] = static_cast<std::uint8_t>((eti_tpl(s) << 2) | (stl >> 8));
        f[at++] = static_cast<std::uint8_t>(stl);
    }
    f[at++] = 0xFF;  // MNSC
    f[at++] = 0xFF;
    std::uint16_t crc = eti_crc(&f[4], at - 4);
    f[at++] = static_cast<std::uint8_t>(crc >> 8);
    f[at++] = static_cast<std::uint8_t>(crc);
    const std::size_t start = at;
    for (const std::uint8_t b : cif.fic) f[at++] = b;
    for (const SubChannel& s : cif.streams) {
        for (const std::uint8_t b : s.data) f[at++] = b;
    }
    crc = eti_crc(&f[start], at - start);
    f[at++] = static_cast<std::uint8_t>(crc >> 8);
    f[at++] = static_cast<std::uint8_t>(crc);
    for (int i = 0; i < 6; ++i) f[at++] = 0xFF;  // reserved and no time stamp
    return f;
}

struct EtiStream {
    Bytes bytes;                                               // what is sent to the demultiplexer
    std::vector<std::array<Cif, kCifsPerFrame>> frames;        // the CIFs the chain has to send
    unsigned used = 0, bad = 0, dropped = 0, padded = 0, rejected = 0;
};

inline void append(Bytes& to, const Bytes& more) { to.insert(to.end(), more.begin(), more.end()); }

// Clean: five transmission frames from CIF 0. With faults: the same service, preceded by bytes that are no frame and by two
// good frames that do not start a transmission frame; CIF 16 with a wrong header CRC, CIF 17 with a wrong data CRC and CIF 18
// missing; and in every CIF a sub-channel with a protection that does not exist (unequal, 8 kbit/s), which is rejected. The faults come after the sixteenth CIF
// so that every slot of the time interleaver has been written.
inline EtiStream eti_stream(bool faults) {
    EtiStream out;
    Random random;
    random.state = faults ? 41U : 40U;
    if (faults) {
        append(out.bytes, random.bytes(1000));
        Random before;
        before.state = 9;
        const auto extra = scenario_frame(before);
        append(out.bytes, eti_frame(extra[2], 2));
        append(out.bytes, eti_frame(extra[3], 3));
        out.dropped = 2;
    }
    for (unsigned t = 0; t < kTransmissionFrames; ++t) {
        auto cifs = scenario_frame(random);
        for (std::size_t c = 0; c < kCifsPerFrame; ++c) {
            const unsigned index = static_cast<unsigned>(t * kCifsPerFrame + c);
            Cif sent = cifs[c];
            if (faults) sent.streams.insert(sent.streams.begin() + 1, SubChannel{kUep, 0, 0, 600, random.bytes(24)});
            Bytes frame = eti_frame(sent, index);
            const bool lost = faults && index >= 16 && index <= 18;
            if (faults && index == 16) frame[4] ^= 0x01;    // header CRC
            if (faults && index == 17) frame[500] ^= 0x10;  // data CRC
            if (!(faults && index == 18)) append(out.bytes, frame);
            if (lost) {
                cifs[c] = Cif{Bytes(96, 0), {}};
                ++out.padded;
                if (index != 18) ++out.bad;
            } else {
                ++out.used;
                if (faults) ++out.rejected;
            }
        }
        out.frames.push_back(cifs);
    }
    return out;
}

}  // namespace synwave::fpga::dab
