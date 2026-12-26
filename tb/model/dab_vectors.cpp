// =============================================================================
// SYNWAVE - tb/model/dab_vectors.cpp
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
// Checks the integer host models against figures of the standard and writes the vectors the testbenches compare with.
//   dab_vectors <directory>
#include <cstdio>
#include <cstdlib>
#include <string>

#include "dab_chain_model.hpp"
#include "dab_combine_model.hpp"
#include "dab_eti_model.hpp"
#include "dab_scenario.hpp"
#include "output_model.hpp"

using namespace synwave::fpga;

namespace {

void require(bool good, const char* what) {
    if (!good) {
        std::fprintf(stderr, "MODEL=FAIL %s\n", what);
        std::exit(1);
    }
}

struct File {
    std::FILE* f;
    File(const std::string& directory, const char* name) : f(std::fopen((directory + "/" + name).c_str(), "wb")) {
        require(f != nullptr, name);
    }
    ~File() { std::fclose(f); }
};

// A word of up to 256 bits built from its most significant field down, written in hexadecimal.
struct Word {
    std::string bits;
    Word& add(unsigned long long value, unsigned width) {
        for (unsigned b = width; b > 0; --b) bits += ((value >> (b - 1)) & 1U) ? '1' : '0';
        return *this;
    }
    void line(std::FILE* f) const {
        const std::string padded = std::string((4 - bits.size() % 4) % 4, '0') + bits;
        for (std::size_t i = 0; i < padded.size(); i += 4) {
            std::fputc("0123456789abcdef"[std::stoul(padded.substr(i, 4), nullptr, 2)], f);
        }
        std::fputc('\n', f);
    }
};

void check_standard() {
    for (const dab::UepRow& r : dab::kUepRows) {
        const dab::Profile p = dab::profile(dab::kUep, r.level - 1, r.rate / 8);
        require(p.supported && p.output_bits() == r.size * dab::kCuBits, "unequal protection: capacity units");
        require(p.input_bytes() == r.rate * 3, "unequal protection: bytes of 24 ms");
    }
    dab::Prbs prbs;
    unsigned first = 0;
    for (int i = 0; i < 16; ++i) first = (first << 1) | prbs.next();
    require(first == 0x07BE, "energy dispersal: the first sixteen bits of clause 10.1");

    const unsigned a[4] = {12, 8, 6, 4}, b[4] = {27, 21, 18, 15};
    for (unsigned level = 0; level < 4; ++level) {
        for (unsigned n = 1; n <= 216; ++n) {
            const dab::Profile p = dab::profile(dab::kEepA, level, n);
            require(p.supported == (a[level] * n <= dab::kCapacityUnits), "set A: which rates fit");
            require(!p.supported || p.output_bits() == a[level] * n * dab::kCuBits, "set A: capacity units");
        }
        for (unsigned n = 1; n <= 57; ++n) {
            const dab::Profile p = dab::profile(dab::kEepB, level, n);
            require(p.supported == (b[level] * n <= dab::kCapacityUnits), "set B: which rates fit");
            require(!p.supported || p.output_bits() == b[level] * n * dab::kCuBits, "set B: capacity units");
        }
    }
    require(dab::profile(dab::kFic, 0, 0).output_bits() == dab::kFicBits, "FIC length");
    require(dab::profile(dab::kFic, 0, 0).input_bytes() == 96, "FIC bytes");

    const auto bins = dab::interleaved_bins();
    require(bins[0] == 2048 - 513 && bins[1] == 2048 - 14 && bins[2] == 329, "frequency interleaver: first carriers");

    dab::Interleaver interleaver;  // numbered CIFs: bit k of CIF r comes from CIF r - d(k)
    static constexpr unsigned delay[16] = {0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15};
    for (unsigned r = 0; r < 40; ++r) {
        for (unsigned k = 0; k < 128; ++k) {
            const unsigned got = interleaver.step(k, (r >> (k / 16 % 6)) & 1U);
            const unsigned d = delay[k % 16];
            const unsigned want = d <= r ? ((r - d) >> (k / 16 % 6)) & 1U : 0U;
            require(got == want, "time interleaving over 40 CIFs");
        }
        interleaver.next_cif();
    }
}

void profile_vectors(const std::string& dir) {
    File out(dir, "profiles.hex");
    for (unsigned kind = 0; kind < 4; ++kind) {
        for (unsigned level = 0; level < 8; ++level) {
            for (unsigned n = 0; n < 256; ++n) {
                const dab::Profile p = dab::profile(kind, level, n);
                Word().add(p.supported, 1).add(p.l1, 12).add(p.l2, 12).add(p.l3, 12).add(p.l4, 12).add(p.padding, 4)
                    .add(p.supported ? p.output_bits() : 0, 17).line(out.f);
            }
        }
    }
}

void coder_vectors(const std::string& dir) {
    File cases(dir, "coder_cases.hex"), bytes(dir, "coder_bytes.hex"), bits(dir, "coder_bits.hex");
    dab::Random random;
    random.state = 7;
    auto add = [&](unsigned kind, unsigned level, unsigned n) {
        const dab::Profile p = dab::profile(kind, level, n);
        require(p.supported, "coder case");
        Word().add(p.input_bytes(), 13).add(kind, 2).add(level, 3).add(n, 8).line(cases.f);
        const dab::Bytes data = random.bytes(p.input_bytes());
        for (const auto b : data) std::fprintf(bytes.f, "%02x\n", b);
        const dab::Bits coded = dab::code(data, p);
        require(coded.size() == p.output_bits(), "punctured length");
        for (const auto b : coded) std::fprintf(bits.f, "%x\n", b);
    };
    add(dab::kFic, 0, 0);
    for (unsigned level = 0; level < 4; ++level) {
        for (const unsigned n : {1U, 2U, 3U, 8U}) add(dab::kEepA, level, n);
        for (const unsigned n : {1U, 4U}) add(dab::kEepB, level, n);
    }
    add(dab::kEepA, 2, 48);
    add(dab::kEepA, 3, 216);  // the whole CIF
    // Table indices 0, 1, 4, 13, 15, 37 and 63 of unequal protection: with and without padding and fourth part.
    for (const unsigned index : {0U, 1U, 4U, 13U, 15U, 37U, 63U}) {
        add(dab::kUep, dab::kUepRows[index].level - 1, dab::kUepRows[index].rate / 8);
    }
}

// Commands of the encoder: {reject, bytes, operation, kind, level, n, sad}. Operations: 0 FIC, 1 open, 2 sub-channel,
// 3 close. A rejected command takes no bytes.
void chain_vectors(const std::string& dir) {
    File commands(dir, "tx_cmd.hex"), bytes(dir, "tx_bytes.hex"), pairs(dir, "tx_pairs.hex"), iq(dir, "tx_iq.hex");
    auto command = [&](bool reject, std::size_t count, unsigned op, unsigned kind, unsigned level, unsigned n, unsigned sad) {
        Word().add(reject, 1).add(count, 13).add(op, 2).add(kind, 2).add(level, 3).add(n, 8).add(sad, 10).line(commands.f);
    };
    auto reject = [&](unsigned op, unsigned kind, unsigned level, unsigned n, unsigned sad) {
        command(true, 0, op, kind, level, n, sad);
    };
    auto send = [&](const dab::Bytes& data) {
        for (const auto b : data) std::fprintf(bytes.f, "%02x\n", b);
    };

    dab::Random random;
    dab::Interleaver interleaver;
    const dab::Ofdm ofdm;
    for (unsigned t = 0; t < dab::kTransmissionFrames; ++t) {
        const auto cifs = dab::scenario_frame(random);
        for (std::size_t c = 0; c < dab::kCifsPerFrame; ++c) {
            const bool first = t == 0 && c == 0;
            if (first) {
                reject(2, dab::kEepA, 2, 8, 0);  // a sub-channel before the CIF is open
                reject(3, 0, 0, 0, 0);           // close without open
            }
            command(false, 0, 1, 0, 0, 0, 0);
            if (first) {
                reject(1, 0, 0, 0, 0);               // open twice
                reject(3, 0, 0, 0, 0);               // close without its FIC
                reject(2, dab::kUep, 1, 1, 0);       // unequal protection has no 8 kbit/s
                reject(2, dab::kEepA, 4, 8, 0);      // equal protection has no level 5
                reject(2, dab::kEepA, 2, 0, 0);      // no bit rate
                reject(2, dab::kEepA, 0, 100, 0);    // longer than a CIF
                reject(2, dab::kEepA, 2, 8, 830);    // runs past the end of the CIF
            }
            bool overlap_tried = false;
            for (const dab::SubChannel& s : cifs[c].streams) {
                command(false, s.data.size(), 2, s.kind, s.level, s.n, s.sad);
                send(s.data);
                if (first && !overlap_tried) {
                    reject(2, dab::kEepA, 2, 1, 47);  // over the last capacity unit of the first sub-channel
                    overlap_tried = true;
                }
            }
            command(false, 96, 0, 0, 0, 0, 0);
            send(cifs[c].fic);
            command(false, 0, 3, 0, 0, 0, 0);
        }
        const dab::Bits frame = dab::frame_bits(cifs, interleaver);
        for (std::size_t s = 0; s < dab::kSymbols - 1; ++s) {
            for (std::size_t n = 0; n < dab::kCarriers; ++n) std::fprintf(pairs.f, "%x\n", dab::pair_of(frame, s, n));
        }
        for (const dab::Iq& sample : ofdm.modulate(frame)) {
            Word().add(static_cast<std::uint16_t>(sample.i), 16).add(static_cast<std::uint16_t>(sample.q), 16).line(iq.f);
        }
    }
}

// The two ETI streams of the demultiplexer: the bytes, the I/Q the chain has to give and, for each, the counters.
void eti_vectors(const std::string& dir) {
    for (const bool faults : {false, true}) {
        const std::string name = faults ? "eti_faults" : "eti_clean";
        const dab::EtiStream stream = dab::eti_stream(faults);
        File bytes(dir, (name + ".hex").c_str()), iq(dir, (name + "_iq.hex").c_str()), counts(dir, (name + "_counts.txt").c_str());
        File binary(dir, (name + ".eti").c_str());
        for (const auto b : stream.bytes) std::fprintf(bytes.f, "%02x\n", b);
        // The stream as a file too, so that an analyzer can read the frames of the clean one.
        require(std::fwrite(stream.bytes.data(), 1, stream.bytes.size(), binary.f) == stream.bytes.size(), "ETI file");
        std::fprintf(counts.f, "+bytes=%zu +used=%u +bad=%u +dropped=%u +padded=%u +rejected=%u\n", stream.bytes.size(),
                     stream.used, stream.bad, stream.dropped, stream.padded, stream.rejected);
        dab::Interleaver interleaver;
        const dab::Ofdm ofdm;
        for (const auto& cifs : stream.frames) {
            for (const dab::Iq& sample : ofdm.modulate(dab::frame_bits(cifs, interleaver))) {
                Word().add(static_cast<std::uint16_t>(sample.i), 16).add(static_cast<std::uint16_t>(sample.q), 16).line(iq.f);
            }
        }
    }
    const std::uint8_t check[9] = {'1', '2', '3', '4', '5', '6', '7', '8', '9'};
    require(dab::eti_crc(check, sizeof check) == 0xD64E, "CRC of ETI: check value");
}

void sum_vectors(const std::string& dir) {
    File in(dir, "sum_in.hex"), expected(dir, "sum_exp.hex");
    dab::Random random;
    random.state = 11;
    out::Sum model;
    unsigned clipped = 0, sounding = 0;
    out::SumInput s;
    for (unsigned t = 0; t < 6000; ++t) {
        for (std::size_t c = 0; c < out::kCarriers; ++c) {
            const bool loud = t >= 1500 && t < 2500;  // four carriers near full scale: the sum saturates
            s.i[c] = loud ? static_cast<std::int16_t>((t & 64U) ? 30000 : -30000)
                          : static_cast<std::int16_t>(static_cast<int>(random.next() % 16001) - 8000);
            s.q[c] = loud ? static_cast<std::int16_t>(-s.i[c]) : static_cast<std::int16_t>(static_cast<int>(random.next() % 16001) - 8000);
            s.gain[c] = loud ? 131072 : (t < 500 ? 32768 : (random.next() % 4 == 0 ? 200000 : random.next() % 60000));
        }
        s.sum_gain = t < 2500 ? 131072 : (t < 3500 ? 50000 : 200000);
        // Already high out of reset does nothing; raised later; dropped; a safety cut with the order still high.
        s.run = t < 20 || (t >= 40 && t < 3000) || (t >= 3200 && t < 4600) || t >= 4700;
        s.safe = !(t == 4000 || (t >= 5200 && t < 5210));
        model.step(s);
        Word w;
        w.add(s.safe, 1).add(s.run, 1).add(s.sum_gain, 18);
        for (std::size_t c = out::kCarriers; c > 0; --c) w.add(s.gain[c - 1], 18);
        for (std::size_t c = out::kCarriers; c > 0; --c) w.add(static_cast<std::uint16_t>(s.i[c - 1]), 16);
        for (std::size_t c = out::kCarriers; c > 0; --c) w.add(static_cast<std::uint16_t>(s.q[c - 1]), 16);
        w.line(in.f);
        Word().add(model.clipped, 1).add(static_cast<std::uint16_t>(model.i), 16).add(static_cast<std::uint16_t>(model.q), 16).line(expected.f);
        clipped += model.clipped;
        sounding += model.i != 0;
        if (t < 40 || t == 4000 || (t > 4000 && t < 4600)) require(model.i == 0 && model.q == 0, "sum: silent without a new order");
    }
    require(clipped > 100 && sounding > 1000, "sum: the cases are not exercised");
}

// The four ensembles side by side: one line per output sample, with the controls, a sample of every channel (taken on
// the outputs that are a multiple of six) and, expected, the output and the two counters of saturations. The first
// kCombineSingle samples are sent one by one with changing controls; the rest back to back with constant ones.
void combine_vectors(const std::string& dir) {
    constexpr unsigned kCombineSamples = 6000, kCombineSingle = 3600;
    File in(dir, "combine_in.hex"), expected(dir, "combine_exp.hex");
    dab::Random random;
    random.state = 4242;
    combine::Combine model;
    combine::Controls c;
    const long long offsets[4] = {-2568000, -856000, 856000, 2568000};
    for (std::size_t n = 0; n < 4; ++n) c.phase_inc[n] = combine::phase_word(offsets[n]);
    std::array<std::int16_t, 4> i{}, q{};
    unsigned sounding = 0, muted_after_cut = 0;
    for (unsigned t = 0; t < kCombineSamples; ++t) {
        const bool loud = t >= 1200 && t < 1800;  // full-scale steps: the filter overshoots and the sum saturates
        if (model.first()) {
            for (std::size_t n = 0; n < 4; ++n) {
                const int step = ((t / 24 + n) % 2) ? 32767 : -32767;
                i[n] = static_cast<std::int16_t>(loud ? step : static_cast<int>(random.next() % 16001) - 8000);
                q[n] = static_cast<std::int16_t>(loud ? step : static_cast<int>(random.next() % 16001) - 8000);
            }
            c.enable = t < 1800 ? 0xFU : t < 2100 ? 0x5U : t < 2400 ? 0x0U : t < 3300 ? 0xAU : 0xFU;
        }
        for (std::size_t n = 0; n < 4; ++n) c.gain[n] = loud ? 131072U : (t >= kCombineSingle ? 60000U : random.next() % 60000U);
        c.sum_gain = t < 2700 || t >= kCombineSingle ? 131072U : 50000U;
        // Low out of reset, then up; dropped once; a safety cut with the order still high, then a new order.
        c.run = (t >= 6 && t < 2900) || (t >= 2950 && t < 3100) || t >= 3150;
        c.safe = !(t >= 3000 && t < 3006);
        model.next(c, i, q);
        Word w;
        w.add(c.safe, 1).add(c.run, 1).add(c.enable, 4).add(c.sum_gain, 18);
        for (std::size_t n = 4; n > 0; --n) w.add(c.gain[n - 1], 18);
        for (std::size_t n = 4; n > 0; --n) w.add(c.phase_inc[n - 1], 48);
        for (std::size_t n = 4; n > 0; --n) w.add(static_cast<std::uint16_t>(i[n - 1]), 16);
        for (std::size_t n = 4; n > 0; --n) w.add(static_cast<std::uint16_t>(q[n - 1]), 16);
        w.line(in.f);
        Word().add(static_cast<std::uint16_t>(model.sum.i), 16).add(static_cast<std::uint16_t>(model.sum.q), 16)
            .add(model.clipped, 16).add(model.limited, 16).line(expected.f);
        sounding += model.sum.i != 0;
        if (t < 6 || (t >= 3000 && t < 3150)) muted_after_cut += model.sum.i == 0 && model.sum.q == 0;
        if (t >= 2106 && t < 2400 && t >= 2100 + 96) require(model.sum.i == 0 && model.sum.q == 0, "combine: all off is silent");
    }
    require(sounding > 2500 && muted_after_cut == 156, "combine: the cases are not exercised");
    require(model.clipped > 20 && model.limited > 20, "combine: no saturation in the cases");
}

void jesd_vectors(const std::string& dir) {
    File ilas(dir, "jesd_ilas.hex"), samples(dir, "jesd_samples.hex"), data(dir, "jesd_data.hex");
    auto line = [](std::FILE* f, const out::LinkWord& w) {
        Word().add(w[2].k, 4).add(w[1].k, 4).add(w[0].k, 4).add(w[2].data, 32).add(w[1].data, 32).add(w[0].data, 32).line(f);
    };
    for (unsigned c = 0; c < 128; ++c) line(ilas.f, out::ilas(c));
    dab::Random random;
    random.state = 23;
    out::JesdData model;
    unsigned end_of_frame = 0, end_of_multiframe = 0;
    for (unsigned c = 0; c < 8000; ++c) {
        std::array<std::int16_t, 3> i{}, q{};
        for (unsigned s = 0; s < 3; ++s) {
            i[s] = static_cast<std::int16_t>(random.next());
            q[s] = static_cast<std::int16_t>(random.next());
        }
        Word().add(static_cast<std::uint16_t>(i[2]), 16).add(static_cast<std::uint16_t>(i[1]), 16).add(static_cast<std::uint16_t>(i[0]), 16)
            .add(static_cast<std::uint16_t>(q[2]), 16).add(static_cast<std::uint16_t>(q[1]), 16).add(static_cast<std::uint16_t>(q[0]), 16)
            .line(samples.f);
        const out::LinkWord w = model.step(i, q, c % 32);
        line(data.f, w);
        for (const auto& lane : w) {
            if (lane.k != 0) (c % 32 == 31 ? end_of_multiframe : end_of_frame) += 1;
        }
    }
    require(end_of_frame > 0 && end_of_multiframe > 0, "JESD: no alignment character replacement in the cases");
}

}  // namespace

int main(int argc, char** argv) {
    require(argc == 2, "usage: dab_vectors <directory>");
    const std::string dir = argv[1];
    check_standard();
    profile_vectors(dir);
    coder_vectors(dir);
    chain_vectors(dir);
    eti_vectors(dir);
    sum_vectors(dir);
    combine_vectors(dir);
    jesd_vectors(dir);
    std::puts("MODEL=PASS");
    return 0;
}
