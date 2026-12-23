// =============================================================================
// SYNWAVE - rtl/synwave_fm_mod.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// FM modulator at complex baseband: phase += carrier_word + mpx * deviation_word / 2^15, then I = cos, Q = sin.
// The words are frequencies as a fraction of the sample rate times 2^32; deviation_word is the maximum deviation.
// The output is zero unless `tx_enable` is 1 (from the transmit guard). Pipeline of two clocks.
module synwave_fm_mod (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               tx_enable,
    input  logic               in_valid,
    input  logic signed [15:0] mpx,
    input  logic signed [31:0] carrier_word,
    input  logic        [31:0] deviation_word,
    output logic               iq_valid,
    output logic signed [15:0] i,
    output logic signed [15:0] q
);
    logic [31:0] phase;
    logic        v0;
    logic signed [15:0] cos_value, sin_value;

    wire signed [48:0] product = mpx * $signed({1'b0, deviation_word});
    wire signed [31:0] offset = product >>> 15;
    wire [11:0] cos_phase = phase[31:20] + 12'd1024;

    synwave_sine_rom u_cos (.clk(clk), .en(v0), .phase(cos_phase), .out(cos_value));
    synwave_sine_rom u_sin (.clk(clk), .en(v0), .phase(phase[31:20]), .out(sin_value));

    assign i = tx_enable ? cos_value : 16'sd0;
    assign q = tx_enable ? sin_value : 16'sd0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase <= 32'd0;
            v0 <= 1'b0;
            iq_valid <= 1'b0;
        end else begin
            v0 <= in_valid;
            iq_valid <= v0;
            if (in_valid) phase <= phase + carrier_word + offset;
        end
    end
endmodule
