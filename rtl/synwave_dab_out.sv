// =============================================================================
// SYNWAVE - rtl/synwave_dab_out.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The I/Q path of four DAB ensembles up to the words of the parallel converter bus: synwave_dab_mux4, synwave_iq_correct,
// synwave_eco_out and the self-test pattern. Simulation only.
// The output is silent when `mute` is 1 or `safe_ok` is 0. Only then can the bus carry a test pattern: the two fixed pairs of
// synwave_eco_out (`test_en`, which goes first) or the pseudo-random sequence of synwave_prbs_gen (`prbs_en`, I in the word
// of the rising edge and Q in the other, one word per `sample_en`). Both are off unless asked for.
// The composite leaves here at 12.288 MS/s: the interpolation to the rate of a converter is not made.
module synwave_dab_out (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               clear,
    input  logic        [3:0]  in_valid,
    output logic        [3:0]  in_ready,
    input  logic        [31:0] in_byte,
    output logic        [3:0]  aligned,
    output logic        [63:0] frames_used,
    output logic        [63:0] frames_bad,
    output logic        [63:0] frames_dropped,
    output logic        [63:0] cifs_padded,
    output logic        [63:0] rejected,
    output logic        [3:0]  clipped,
    input  logic               safe_ok,
    input  logic               run,
    input  logic        [17:0] sum_gain,
    input  logic        [3:0]  channel_enable,
    input  logic        [71:0] gain,
    input  logic        [191:0] phase_inc,
    input  logic               sample_en,
    output logic        [31:0] clip_count,
    output logic        [31:0] limit_count,
    // Correction of the modulator (see synwave_iq_correct).
    input  logic               cal_load,
    input  logic               cal_enable,
    input  logic        [17:0] cal_gain_i,
    input  logic        [17:0] cal_gain_q,
    input  logic signed [17:0] cal_cross,
    input  logic signed [15:0] cal_dc_i,
    input  logic signed [15:0] cal_dc_q,
    output logic               cal_active,
    output logic        [15:0] cal_refused,
    output logic        [31:0] cal_clip_count,
    // Output words and self-test.
    input  logic               mute,
    input  logic               test_en,
    input  logic        [63:0] test_words,
    input  logic               prbs_en,
    input  logic               prbs_sel15,
    output logic               out_valid,
    output logic        [15:0] d_rise,
    output logic        [15:0] d_fall,
    output logic               testing
);
    logic               sum_valid, cal_valid, eco_valid, eco_testing, frame_rise, frame_fall;
    logic signed [15:0] sum_i, sum_q, cal_i, cal_q;
    logic        [15:0] eco_rise, eco_fall;
    logic        [31:0] pattern, held;
    logic               pattern_on, pattern_valid;

    wire silent = mute || !safe_ok;
    wire pattern_wanted = silent && prbs_en && !test_en;

    synwave_dab_mux4 mux (
        .clk(clk), .rst_n(rst_n), .clear(clear), .in_valid(in_valid), .in_ready(in_ready), .in_byte(in_byte),
        .aligned(aligned), .frames_used(frames_used), .frames_bad(frames_bad), .frames_dropped(frames_dropped),
        .cifs_padded(cifs_padded), .rejected(rejected), .clipped(clipped), .safe_ok(safe_ok), .run(run),
        .sum_gain(sum_gain), .channel_enable(channel_enable), .gain(gain), .phase_inc(phase_inc), .sample_en(sample_en),
        .out_valid(sum_valid), .out_i(sum_i), .out_q(sum_q), .clip_count(clip_count), .limit_count(limit_count)
    );

    synwave_iq_correct correct (
        .clk(clk), .rst_n(rst_n), .mute(silent), .load(cal_load), .enable_in(cal_enable), .gain_i_in(cal_gain_i),
        .gain_q_in(cal_gain_q), .cross_in(cal_cross), .dc_i_in(cal_dc_i), .dc_q_in(cal_dc_q), .in_valid(sum_valid),
        .in_i(sum_i), .in_q(sum_q), .out_valid(cal_valid), .out_i(cal_i), .out_q(cal_q), .active(cal_active),
        .refused(cal_refused), .clip_count(cal_clip_count)
    );

    synwave_eco_out eco (
        .clk(clk), .rst_n(rst_n), .mute(silent), .test_en(test_en), .test_words(test_words), .in_valid(cal_valid),
        .in_i(cal_i), .in_q(cal_q), .out_valid(eco_valid), .d_rise(eco_rise), .d_fall(eco_fall), .frame_rise(frame_rise),
        .frame_fall(frame_fall), .testing(eco_testing)
    );

    synwave_prbs_gen prbs (
        .clk(clk), .rst_n(rst_n), .clear(!pattern_wanted), .sel15(prbs_sel15), .next(pattern_wanted && sample_en),
        .word(pattern)
    );

    // `silent` is checked again on the way out: the pattern leaves in the same clock in which the mute does.
    wire pattern_out = pattern_on && silent;
    assign out_valid = pattern_out ? pattern_valid : eco_valid;
    assign d_rise = pattern_out ? held[31:16] : eco_rise;
    assign d_fall = pattern_out ? held[15:0] : eco_fall;
    assign testing = pattern_out || eco_testing;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pattern_on <= 1'b0;
            pattern_valid <= 1'b0;
            held <= 32'd0;
        end else begin
            pattern_on <= pattern_wanted;
            pattern_valid <= pattern_wanted && sample_en;
            if (pattern_wanted && sample_en) held <= pattern;
        end
    end
endmodule
