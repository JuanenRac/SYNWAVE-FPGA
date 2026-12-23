// =============================================================================
// SYNWAVE - rtl/synwave_fm_chain.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Pre-emphasis, stereo multiplex with RDS, deviation limit and FM modulator, all at one sample rate: the audio must
// already be at that rate and band-limited (no resampler and no audio low-pass here). The levels and words are inputs, set
// by whoever owns the profile; nothing has a built-in operating value. I/Q are zero unless `tx_enable` is 1.
module synwave_fm_chain (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               tx_enable,
    input  logic               in_valid,
    input  logic signed [15:0] left,
    input  logic signed [15:0] right,
    input  logic        [17:0] preemph_k,
    input  logic        [31:0] pilot_inc,
    input  logic        [14:0] audio_level,
    input  logic        [14:0] pilot_level,
    input  logic        [14:0] rds_level,
    input  logic               limit_en,
    input  logic               stereo_en,
    input  logic               rds_en,
    output logic               rds_bit_take,
    input  logic               rds_bit,
    input  logic signed [31:0] carrier_word,
    input  logic        [31:0] deviation_word,
    output logic               mpx_valid,
    output logic signed [15:0] mpx,
    output logic               clipped,
    output logic               iq_valid,
    output logic signed [15:0] i,
    output logic signed [15:0] q
);
    logic signed [23:0] left_pre, right_pre;
    logic pre_valid, pre_valid_right;

    synwave_preemph u_left (.clk(clk), .rst_n(rst_n), .in_valid(in_valid), .x(left), .k(preemph_k), .out_valid(pre_valid), .y(left_pre));
    synwave_preemph u_right (.clk(clk), .rst_n(rst_n), .in_valid(in_valid), .x(right), .k(preemph_k), .out_valid(pre_valid_right), .y(right_pre));

    synwave_mpx_gen u_mpx (
        .clk(clk), .rst_n(rst_n), .in_valid(pre_valid), .left(left_pre), .right(right_pre), .pilot_inc(pilot_inc),
        .audio_level(audio_level), .pilot_level(pilot_level), .rds_level(rds_level), .limit_en(limit_en),
        .stereo_en(stereo_en), .rds_en(rds_en), .rds_bit_take(rds_bit_take), .rds_bit(rds_bit),
        .mpx_valid(mpx_valid), .mpx(mpx), .clipped(clipped)
    );

    synwave_fm_mod u_fm (
        .clk(clk), .rst_n(rst_n), .tx_enable(tx_enable), .in_valid(mpx_valid), .mpx(mpx), .carrier_word(carrier_word),
        .deviation_word(deviation_word), .iq_valid(iq_valid), .i(i), .q(q)
    );
endmodule
