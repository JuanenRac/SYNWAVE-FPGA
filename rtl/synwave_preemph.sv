// =============================================================================
// SYNWAVE - rtl/synwave_preemph.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// First-order FM pre-emphasis, one sample per `in_valid`: y[n] = x[n] + k (x[n] - x[n-1]), with k in Q.12.
// For a time constant tau at a sample rate fs, k = a / (1 - a) with a = exp(-1 / (tau fs)). k = 0 leaves the audio flat.
module synwave_preemph (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               in_valid,
    input  logic signed [15:0] x,
    input  logic        [17:0] k,
    output logic               out_valid,
    output logic signed [23:0] y
);
    logic signed [15:0] x1;

    wire signed [16:0] diff = $signed({x[15], x}) - $signed({x1[15], x1});
    wire signed [35:0] product = diff * $signed({1'b0, k});
    wire signed [35:0] sum = (product >>> 12) + x;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x1 <= 16'sd0;
            y <= 24'sd0;
            out_valid <= 1'b0;
        end else begin
            out_valid <= in_valid;
            if (in_valid) begin
                x1 <= x;
                y <= sum[23:0];
            end
        end
    end
endmodule
