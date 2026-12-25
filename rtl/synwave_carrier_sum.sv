// =============================================================================
// SYNWAVE - rtl/synwave_carrier_sum.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Sum of the carriers (already at their place in frequency), with a gain for each, a ramp and the digital mute.
// Gains are Q1.17: 131072 is 1.0, and more counts as 1.0. The output is rounded, saturated to +-32767 and counted.
// `run` ramps the sum gain up and down. `safe_ok` low zeroes the output at once, without a ramp; after it, and after reset,
// `run` has to be seen at 0 before a new rise does anything. It only takes permission away: it is not the RF guard.
module synwave_carrier_sum #(
    parameter N = 4,
    parameter RAMP_UP = 700,      // steps of the ramp per sample, out of 131072
    parameter RAMP_DOWN = 1900
) (
    input  logic                     clk,
    input  logic                     rst_n,
    input  logic                     safe_ok,
    input  logic                     run,
    input  logic        [17:0]       sum_gain,
    input  logic        [N*18-1:0]   gain,      // carrier c in bits 18c+17..18c
    input  logic                     in_valid,
    input  logic        [N*16-1:0]   in_i,
    input  logic        [N*16-1:0]   in_q,
    output logic                     out_valid,
    output logic signed [15:0]       out_i,
    output logic signed [15:0]       out_q,
    output logic        [31:0]       clip_count,
    output logic        [17:0]       ramp_level  // the gain of the sum applied now, Q1.17
);
    localparam logic signed [47:0] UNITY = 48'sd131072, HALF = 48'sd65536;
    localparam logic signed [47:0] TOP = 48'sd32767;

    logic signed [47:0] ramp, target, acc_i, acc_q, scaled_i, scaled_q, g, sample_i, sample_q;
    logic signed [15:0] held_i, held_q;
    logic               blocked;
    integer             c;

    always @* begin
        acc_i = 48'sd0;
        acc_q = 48'sd0;
        for (c = 0; c < N; c = c + 1) begin
            g = $signed({30'd0, gain[c*18 +: 18]});
            if (g > UNITY) g = UNITY;
            sample_i = $signed(in_i[c*16 +: 16]);
            sample_q = $signed(in_q[c*16 +: 16]);
            acc_i = acc_i + sample_i * g;
            acc_q = acc_q + sample_q * g;
        end
        scaled_i = (((acc_i + HALF) >>> 17) * ramp + HALF) >>> 17;
        scaled_q = (((acc_q + HALF) >>> 17) * ramp + HALF) >>> 17;
        target = run ? $signed({30'd0, sum_gain}) : 48'sd0;
        if (target > UNITY) target = UNITY;
    end

    assign ramp_level = ramp[17:0];

    wire over = scaled_i > TOP || scaled_i < -TOP || scaled_q > TOP || scaled_q < -TOP;

    function automatic logic signed [15:0] limit(input logic signed [47:0] x);
        if (x > TOP) limit = 16'sd32767;
        else if (x < -TOP) limit = -16'sd32767;
        else limit = x[15:0];
    endfunction

    assign out_i = safe_ok ? held_i : 16'sd0;
    assign out_q = safe_ok ? held_q : 16'sd0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ramp <= 48'sd0;
            blocked <= 1'b1;
            held_i <= 16'sd0;
            held_q <= 16'sd0;
            out_valid <= 1'b0;
            clip_count <= 32'd0;
        end else begin
            out_valid <= in_valid;
            if (!safe_ok) begin
                ramp <= 48'sd0;
                blocked <= 1'b1;
                held_i <= 16'sd0;
                held_q <= 16'sd0;
            end else if (blocked) begin
                if (!run) blocked <= 1'b0;
                if (in_valid) begin
                    held_i <= 16'sd0;
                    held_q <= 16'sd0;
                end
            end else if (in_valid) begin
                held_i <= limit(scaled_i);
                held_q <= limit(scaled_q);
                if (over) clip_count <= clip_count + 32'd1;
                if (ramp < target) ramp <= ramp + RAMP_UP > target ? target : ramp + RAMP_UP;
                else ramp <= ramp - RAMP_DOWN < target ? target : ramp - RAMP_DOWN;
            end
        end
    end
endmodule
