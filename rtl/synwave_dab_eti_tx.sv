// =============================================================================
// SYNWAVE - rtl/synwave_dab_eti_tx.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// One DAB mode I ensemble from ETI(NI) to I/Q: synwave_dab_eti and synwave_dab_tx. I/Q are zero unless `tx_enable` is 1.
module synwave_dab_eti_tx (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               clear,
    input  logic               tx_enable,
    input  logic               in_valid,
    output logic               in_ready,
    input  logic        [7:0]  in_byte,
    output logic               aligned,
    output logic        [15:0] frames_used,
    output logic        [15:0] frames_bad,
    output logic        [15:0] frames_dropped,
    output logic        [15:0] cifs_padded,
    output logic        [15:0] rejected,
    output logic               out_valid,
    input  logic               out_ready,
    output logic signed [15:0] out_i,
    output logic signed [15:0] out_q,
    output logic               clipped
);
    logic       cmd_valid, cmd_ready, data_valid, data_ready;
    logic [1:0] cmd_op, cmd_kind;
    logic [2:0] cmd_level;
    logic [7:0] cmd_n, data_byte;
    logic [9:0] cmd_sad;

    synwave_dab_eti demux (
        .clk(clk), .rst_n(rst_n), .in_valid(in_valid), .in_ready(in_ready), .in_byte(in_byte), .cmd_valid(cmd_valid),
        .cmd_ready(cmd_ready), .cmd_op(cmd_op), .cmd_kind(cmd_kind), .cmd_level(cmd_level), .cmd_n(cmd_n), .cmd_sad(cmd_sad),
        .rejected(rejected), .data_valid(data_valid), .data_ready(data_ready), .data_byte(data_byte), .aligned(aligned),
        .frames_used(frames_used), .frames_bad(frames_bad), .frames_dropped(frames_dropped), .cifs_padded(cifs_padded)
    );

    synwave_dab_tx chain (
        .clk(clk), .rst_n(rst_n), .clear(clear), .tx_enable(tx_enable), .cmd_valid(cmd_valid), .cmd_ready(cmd_ready),
        .cmd_op(cmd_op), .cmd_kind(cmd_kind), .cmd_level(cmd_level), .cmd_n(cmd_n), .cmd_sad(cmd_sad), .rejected(rejected),
        .in_valid(data_valid), .in_ready(data_ready), .in_byte(data_byte), .out_valid(out_valid), .out_ready(out_ready),
        .out_i(out_i), .out_q(out_q), .clipped(clipped)
    );
endmodule
