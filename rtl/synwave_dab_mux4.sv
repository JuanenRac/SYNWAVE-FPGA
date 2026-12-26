// =============================================================================
// SYNWAVE - rtl/synwave_dab_mux4.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Four DAB mode I ensembles from ETI(NI) to one I/Q stream at 12.288 MS/s: four synwave_dab_eti_tx and synwave_dab_combine
// (see there for the gains, the frequencies and the mute). Each ensemble has its own bytes and counters; counter c is in
// bits 16c+15..16c. The ensembles leave sample for sample together; there is no time stamp. Simulation only.
module synwave_dab_mux4 (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               clear,
    input  logic [3:0]         in_valid,
    output logic [3:0]         in_ready,
    input  logic [31:0]        in_byte,
    output logic [3:0]         aligned,
    output logic [63:0]        frames_used,
    output logic [63:0]        frames_bad,
    output logic [63:0]        frames_dropped,
    output logic [63:0]        cifs_padded,
    output logic [63:0]        rejected,
    output logic [3:0]         clipped,        // a modulator saturated
    input  logic               safe_ok,
    input  logic               run,
    input  logic [17:0]        sum_gain,
    input  logic [3:0]         channel_enable,
    input  logic [71:0]        gain,
    input  logic [191:0]       phase_inc,
    input  logic               sample_en,
    output logic               out_valid,
    output logic signed [15:0] out_i,
    output logic signed [15:0] out_q,
    output logic [31:0]        clip_count,
    output logic [31:0]        limit_count
);
    logic [3:0]  base_valid, base_ready;
    logic [63:0] base_i, base_q;

    genvar c;
    generate
        for (c = 0; c < 4; c = c + 1) begin : ensemble
            synwave_dab_eti_tx chain (
                .clk(clk), .rst_n(rst_n), .clear(clear), .tx_enable(channel_enable[c]), .in_valid(in_valid[c]),
                .in_ready(in_ready[c]), .in_byte(in_byte[c*8 +: 8]), .aligned(aligned[c]),
                .frames_used(frames_used[c*16 +: 16]), .frames_bad(frames_bad[c*16 +: 16]),
                .frames_dropped(frames_dropped[c*16 +: 16]), .cifs_padded(cifs_padded[c*16 +: 16]),
                .rejected(rejected[c*16 +: 16]), .out_valid(base_valid[c]), .out_ready(base_ready[c]),
                .out_i(base_i[c*16 +: 16]), .out_q(base_q[c*16 +: 16]), .clipped(clipped[c])
            );
        end
    endgenerate

    synwave_dab_combine combine (
        .clk(clk), .rst_n(rst_n), .safe_ok(safe_ok), .run(run), .sum_gain(sum_gain), .channel_enable(channel_enable),
        .gain(gain), .phase_inc(phase_inc), .in_valid(base_valid), .in_ready(base_ready), .in_i(base_i), .in_q(base_q),
        .sample_en(sample_en), .out_valid(out_valid), .out_i(out_i), .out_q(out_q), .clip_count(clip_count),
        .limit_count(limit_count)
    );
endmodule
