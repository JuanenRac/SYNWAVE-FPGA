// =============================================================================
// SYNWAVE - rtl/synwave_dab_combine.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Puts N DAB ensembles, each at 2.048 MS/s, side by side in one I/Q stream at 12.288 MS/s: interpolation by 6 (polyphase
// FIR of 96 taps), a numerically controlled oscillator per channel, and synwave_carrier_sum for the gains, the ramp, the
// saturation and the mute.
//
// One output sample is made on a clock with `sample_en` when every enabled channel has its sample (needed once every six
// outputs); a channel that is late stops all of them, so they stay aligned. A channel that is not enabled is not waited
// for, its input is taken and thrown away and it adds nothing. `channel_enable` is read once every six outputs.
// `phase_inc` is the frequency of a channel as a fraction of the output rate times 2^48, signed: the host computes it.
// Nothing comes out unless `safe_ok` is 1, `run` has risen after being 0, and a channel is enabled with a gain.
// The arithmetic of one output is done in one clock: this is a simulation model of the function, not a pipeline for a device.
module synwave_dab_combine #(
    parameter N = 4,
    parameter COEFFICIENTS = "rtl/synwave_dab_interp6.hex",
    parameter SINE = "rtl/synwave_sine_table.hex",
    parameter RAMP_UP = 700,
    parameter RAMP_DOWN = 1900
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               safe_ok,
    input  logic               run,
    input  logic [17:0]        sum_gain,       // Q1.17
    input  logic [N-1:0]       channel_enable,
    input  logic [N*18-1:0]    gain,           // Q1.17, channel c in bits 18c+17..18c
    input  logic [N*48-1:0]    phase_inc,
    input  logic [N-1:0]       in_valid,
    output logic [N-1:0]       in_ready,
    input  logic [N*16-1:0]    in_i,
    input  logic [N*16-1:0]    in_q,
    input  logic               sample_en,
    output logic               out_valid,
    output logic signed [15:0] out_i,
    output logic signed [15:0] out_q,
    output logic [31:0]        clip_count,     // saturations of the sum
    output logic [31:0]        limit_count     // saturations of a filter or a mixer
);
    localparam integer FACTOR = 6, TAPS = 16;  // taps of each of the six phases

    logic signed [17:0] coefficient [0:FACTOR*TAPS-1];  // Q1.16
    logic [15:0]        quarter [0:1023];
    initial $readmemh(COEFFICIENTS, coefficient);
    initial $readmemh(SINE, quarter);

    logic signed [15:0] history_i [0:N-1][0:TAPS-1];  // 0 is the newest
    logic signed [15:0] history_q [0:N-1][0:TAPS-1];
    logic [47:0]        phase [0:N-1];
    logic [47:0]        angle [0:N-1];                // of the output being computed
    logic [2:0]         step, step_now;
    logic               computing, mixed_valid;
    logic [N*16-1:0]    mixed_i, mixed_q;

    wire first = step == 3'd0;
    wire advance = sample_en && (!first || &(in_valid | ~channel_enable));
    assign in_ready = ~channel_enable | {N{advance && first}};

    // Same table and rule as synwave_sine_rom: 32767 sin(2 pi (p + 0.5) / 4096).
    function automatic logic signed [15:0] sine(input logic [11:0] p);
        logic [9:0] index;
        index = p[10] ? ~p[9:0] : p[9:0];
        sine = p[11] ? -$signed(quarter[index]) : $signed(quarter[index]);
    endfunction

    function automatic logic signed [15:0] limit(input logic signed [47:0] x);
        if (x > 48'sd32767) limit = 16'sd32767;
        else if (x < -48'sd32767) limit = -16'sd32767;
        else limit = x[15:0];
    endfunction

    function automatic logic over(input logic signed [47:0] x);
        over = x > 48'sd32767 || x < -48'sd32767;
    endfunction

    integer c, t, limited;
    logic signed [47:0] acc_i, acc_q, mix_i, mix_q;
    logic signed [15:0] y_i, y_q, cosine_value, sine_value;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            step <= 3'd0;
            step_now <= 3'd0;
            computing <= 1'b0;
            mixed_valid <= 1'b0;
            mixed_i <= {N*16{1'b0}};
            mixed_q <= {N*16{1'b0}};
            limit_count <= 32'd0;
            for (c = 0; c < N; c = c + 1) begin
                phase[c] <= 48'd0;
                angle[c] <= 48'd0;
                for (t = 0; t < TAPS; t = t + 1) begin
                    history_i[c][t] <= 16'sd0;
                    history_q[c][t] <= 16'sd0;
                end
            end
        end else begin
            computing <= advance;
            mixed_valid <= computing;
            if (advance) begin
                step <= step == FACTOR - 1 ? 3'd0 : step + 3'd1;
                step_now <= step;
                for (c = 0; c < N; c = c + 1) begin
                    angle[c] <= phase[c];
                    phase[c] <= phase[c] + phase_inc[c*48 +: 48];
                    if (first) begin
                        for (t = TAPS - 1; t > 0; t = t - 1) begin
                            history_i[c][t] <= history_i[c][t-1];
                            history_q[c][t] <= history_q[c][t-1];
                        end
                        history_i[c][0] <= channel_enable[c] ? $signed(in_i[c*16 +: 16]) : 16'sd0;
                        history_q[c][0] <= channel_enable[c] ? $signed(in_q[c*16 +: 16]) : 16'sd0;
                    end
                end
            end
            if (computing) begin
                limited = 0;
                for (c = 0; c < N; c = c + 1) begin
                    acc_i = 48'sd32768;
                    acc_q = 48'sd32768;
                    for (t = 0; t < TAPS; t = t + 1) begin
                        acc_i = acc_i + history_i[c][t] * coefficient[t*FACTOR + step_now];
                        acc_q = acc_q + history_q[c][t] * coefficient[t*FACTOR + step_now];
                    end
                    acc_i = acc_i >>> 16;
                    acc_q = acc_q >>> 16;
                    if (over(acc_i) || over(acc_q)) limited = limited + 1;
                    y_i = limit(acc_i);
                    y_q = limit(acc_q);
                    cosine_value = sine(angle[c][47:36] + 12'd1024);
                    sine_value = sine(angle[c][47:36]);
                    mix_i = y_i * cosine_value - y_q * sine_value;
                    mix_q = y_i * sine_value + y_q * cosine_value;
                    mix_i = (mix_i + 48'sd16384) >>> 15;
                    mix_q = (mix_q + 48'sd16384) >>> 15;
                    if (over(mix_i) || over(mix_q)) limited = limited + 1;
                    mixed_i[c*16 +: 16] <= limit(mix_i);
                    mixed_q[c*16 +: 16] <= limit(mix_q);
                end
                limit_count <= limit_count + limited;
            end
        end
    end

    logic [17:0] ramp_level;

    synwave_carrier_sum #(.N(N), .RAMP_UP(RAMP_UP), .RAMP_DOWN(RAMP_DOWN)) sum (
        .clk(clk), .rst_n(rst_n), .safe_ok(safe_ok), .run(run), .sum_gain(sum_gain), .gain(gain), .in_valid(mixed_valid),
        .in_i(mixed_i), .in_q(mixed_q), .out_valid(out_valid), .out_i(out_i), .out_q(out_q), .clip_count(clip_count),
        .ramp_level(ramp_level)
    );
endmodule
