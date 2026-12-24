// =============================================================================
// SYNWAVE - rtl/synwave_eco_out.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Parallel output of the smaller variant (a 16-bit DAC bus at double data rate): for each sample, I on the rising edge with
// FRAME high and Q on the falling edge with FRAME low. It gives the two words of the cycle; the double data rate registers,
// the clock output and its phase sweep are primitives of a device and are not here.
// `mute` sends zeros. The test pattern (two alternating I/Q pairs, for the sample error detector of the DAC) is only taken
// while muted, so it can never go out as a transmission.
module synwave_eco_out (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        mute,
    input  logic        test_en,
    input  logic [63:0] test_words,  // {I1, Q1, I0, Q0}
    input  logic        in_valid,
    input  logic [15:0] in_i,
    input  logic [15:0] in_q,
    output logic        out_valid,
    output logic [15:0] d_rise,
    output logic [15:0] d_fall,
    output logic        frame_rise,
    output logic        frame_fall,
    output logic        testing
);
    logic second;
    wire pattern = mute && test_en;

    assign frame_rise = out_valid;
    assign frame_fall = 1'b0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_valid <= 1'b0;
            d_rise <= 16'd0;
            d_fall <= 16'd0;
            testing <= 1'b0;
            second <= 1'b0;
        end else begin
            out_valid <= in_valid || pattern;
            testing <= pattern;
            second <= pattern && !second;
            if (pattern) begin
                d_rise <= second ? test_words[63:48] : test_words[31:16];
                d_fall <= second ? test_words[47:32] : test_words[15:0];
            end else if (mute || !in_valid) begin
                d_rise <= 16'd0;
                d_fall <= 16'd0;
            end else begin
                d_rise <= in_i;
                d_fall <= in_q;
            end
        end
    end
endmodule
