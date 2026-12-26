// =============================================================================
// SYNWAVE - rtl/synwave_iq_correct.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Correction of an imperfect analog I/Q modulator, applied to the baseband before the converter:
//     i' = gain_i * i + dc_i            q' = gain_q * q + cross * i + dc_q
// gain_i and gain_q are unsigned Q2.16 (65536 is 1.0), cross is signed Q2.16, the offsets are in output units. The matrix
// corrects gain and phase imbalance up to a constant rotation and scale; the offsets cancel the carrier leakage.
// The coefficients are taken together on `load`. A set out of the window (gains 0.5 to 1.5, |cross| to 0.5, |offset| to
// 4096) is refused, counted, and the set in use is kept. A load with `enable_in` 0 switches the correction off, which is
// also its state after reset: samples pass unchanged. `mute` gives zeros at once, offsets included.
// The result is rounded, saturated to +-32767 and counted. Where the coefficients come from (measurement, storage in the
// converter module, signature) is for the host. Simulation only.
module synwave_iq_correct (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               mute,
    input  logic               load,
    input  logic               enable_in,
    input  logic        [17:0] gain_i_in,
    input  logic        [17:0] gain_q_in,
    input  logic signed [17:0] cross_in,
    input  logic signed [15:0] dc_i_in,
    input  logic signed [15:0] dc_q_in,
    input  logic               in_valid,
    input  logic signed [15:0] in_i,
    input  logic signed [15:0] in_q,
    output logic               out_valid,
    output logic signed [15:0] out_i,
    output logic signed [15:0] out_q,
    output logic               active,      // a correction is applied
    output logic        [15:0] refused,     // sets of coefficients refused
    output logic        [31:0] clip_count   // samples saturated
);
    localparam logic signed [47:0] TOP = 48'sd32767;

    logic        [17:0] gain_i, gain_q;
    logic signed [17:0] cross_gain;
    logic signed [15:0] dc_i, dc_q, held_i, held_q;
    logic signed [47:0] sample_i, sample_q, factor_i, factor_q, factor_cross, offset_i, offset_q, sum_i, sum_q;

    wire in_window = gain_i_in >= 18'd32768 && gain_i_in <= 18'd98304 && gain_q_in >= 18'd32768
                     && gain_q_in <= 18'd98304 && cross_in >= -18'sd32768 && cross_in <= 18'sd32768
                     && dc_i_in >= -16'sd4096 && dc_i_in <= 16'sd4096 && dc_q_in >= -16'sd4096 && dc_q_in <= 16'sd4096;

    always @* begin
        sample_i = in_i;
        sample_q = in_q;
        factor_i = $signed({1'b0, gain_i});
        factor_q = $signed({1'b0, gain_q});
        factor_cross = cross_gain;
        offset_i = dc_i;
        offset_q = dc_q;
        if (active) begin
            sum_i = ((factor_i * sample_i + 48'sd32768) >>> 16) + offset_i;
            sum_q = ((factor_q * sample_q + factor_cross * sample_i + 48'sd32768) >>> 16) + offset_q;
        end else begin
            sum_i = sample_i;
            sum_q = sample_q;
        end
    end

    wire over = active && (sum_i > TOP || sum_i < -TOP || sum_q > TOP || sum_q < -TOP);

    function automatic logic signed [15:0] limit(input logic signed [47:0] x, input logic on);
        if (on && x > TOP) limit = 16'sd32767;
        else if (on && x < -TOP) limit = -16'sd32767;
        else limit = x[15:0];
    endfunction

    assign out_i = mute ? 16'sd0 : held_i;
    assign out_q = mute ? 16'sd0 : held_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active <= 1'b0;
            gain_i <= 18'd65536;
            gain_q <= 18'd65536;
            cross_gain <= 18'sd0;
            dc_i <= 16'sd0;
            dc_q <= 16'sd0;
            held_i <= 16'sd0;
            held_q <= 16'sd0;
            out_valid <= 1'b0;
            refused <= 16'd0;
            clip_count <= 32'd0;
        end else begin
            out_valid <= in_valid;
            if (mute) begin
                held_i <= 16'sd0;
                held_q <= 16'sd0;
            end else if (in_valid) begin
                held_i <= limit(sum_i, active);
                held_q <= limit(sum_q, active);
                if (over) clip_count <= clip_count + 32'd1;
            end
            if (load) begin
                if (!enable_in) active <= 1'b0;
                else if (in_window) begin
                    active <= 1'b1;
                    gain_i <= gain_i_in;
                    gain_q <= gain_q_in;
                    cross_gain <= cross_in;
                    dc_i <= dc_i_in;
                    dc_q <= dc_q_in;
                end else refused <= refused + 16'd1;
            end
        end
    end
endmodule
