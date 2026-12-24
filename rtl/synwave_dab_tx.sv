// =============================================================================
// SYNWAVE - rtl/synwave_dab_tx.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The DAB chain of one ensemble: synwave_dab_encoder and synwave_dab_ofdm. The modulator starts by itself when a frame has
// been assembled. I/Q are zero unless `tx_enable` is 1.
module synwave_dab_tx (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               clear,
    input  logic               tx_enable,
    input  logic               cmd_valid,
    output logic               cmd_ready,
    input  logic        [1:0]  cmd_op,
    input  logic        [1:0]  cmd_kind,
    input  logic        [1:0]  cmd_level,
    input  logic        [7:0]  cmd_n,
    input  logic        [9:0]  cmd_sad,
    output logic        [15:0] rejected,
    input  logic               in_valid,
    output logic               in_ready,
    input  logic        [7:0]  in_byte,
    output logic               out_valid,
    input  logic               out_ready,
    output logic signed [15:0] out_i,
    output logic signed [15:0] out_q,
    output logic               clipped
);
    logic       frame_ready, busy, din_valid, din_ready;
    logic [1:0] din;

    synwave_dab_encoder encoder (
        .clk(clk), .rst_n(rst_n), .clear(clear), .cmd_valid(cmd_valid), .cmd_ready(cmd_ready), .cmd_op(cmd_op),
        .cmd_kind(cmd_kind), .cmd_level(cmd_level), .cmd_n(cmd_n), .cmd_sad(cmd_sad), .rejected(rejected),
        .in_valid(in_valid), .in_ready(in_ready), .in_byte(in_byte), .frame_ready(frame_ready), .dout_valid(din_valid),
        .dout_ready(din_ready), .dout(din)
    );

    synwave_dab_ofdm ofdm (
        .clk(clk), .rst_n(rst_n), .tx_enable(tx_enable), .start(frame_ready && !busy), .busy(busy), .din_valid(din_valid),
        .din_ready(din_ready), .din(din), .out_valid(out_valid), .out_ready(out_ready), .out_i(out_i), .out_q(out_q),
        .clipped(clipped)
    );
endmodule
