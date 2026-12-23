// =============================================================================
// SYNWAVE - rtl/synwave_mpx_gen.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Stereo multiplex (ITU-R BS.450) with RDS, one output sample per input sample. Full scale (32767) is the maximum deviation.
//   mpx = M + S sin(2 p) + pilot_level sin(p) + rds_level rds(t) sin(3 p),  M = (L + R) / 2,  S = (L - R) / 2
// L and R arrive already pre-emphasised and are scaled by `audio_level` (Q.15). With `limit_en` each is also clipped to
// +-audio_level, which bounds |M| + |S| by the same figure; the sum is always clamped to full scale, so the deviation
// cannot pass the maximum whatever the levels are. `pilot_inc` is the pilot frequency as a fraction of the sample rate
// times 2^32. Pipeline of four clocks.
module synwave_mpx_gen (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               in_valid,
    input  logic signed [23:0] left,
    input  logic signed [23:0] right,
    input  logic        [31:0] pilot_inc,
    input  logic        [14:0] audio_level,
    input  logic        [14:0] pilot_level,
    input  logic        [14:0] rds_level,
    input  logic               limit_en,
    input  logic               stereo_en,
    input  logic               rds_en,
    output logic               rds_bit_take,
    input  logic               rds_bit,
    output logic               mpx_valid,
    output logic signed [15:0] mpx,
    output logic               clipped   // sticky: the audio limiter or the final clamp has acted
);
    logic [31:0] phase;
    logic [3:0]  cycle;      // pilot periods inside the RDS bit
    logic        bit_start;  // the next sample starts an RDS bit
    logic [31:0] phase_s0;
    logic signed [23:0] left_s0, right_s0;
    logic [3:0]  cycle_s0;
    logic        v0, v1, v2;

    assign rds_bit_take = in_valid && bit_start;

    wire [32:0] phase_next = {1'b0, phase} + {1'b0, pilot_inc};

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase <= 32'd0;
            cycle <= 4'd0;
            bit_start <= 1'b1;
            phase_s0 <= 32'd0;
            cycle_s0 <= 4'd0;
            left_s0 <= 24'sd0;
            right_s0 <= 24'sd0;
            v0 <= 1'b0;
        end else begin
            v0 <= in_valid;
            if (in_valid) begin
                phase_s0 <= phase;
                cycle_s0 <= cycle;
                left_s0 <= left;
                right_s0 <= right;
                phase <= phase_next[31:0];
                if (phase_next[32]) cycle <= cycle + 4'd1;
                bit_start <= phase_next[32] && cycle == 4'd15;
            end
        end
    end

    // Stage 1: level and limiter, the three carriers and the RDS pulse.
    wire signed [39:0] left_product = left_s0 * $signed({1'b0, audio_level});
    wire signed [39:0] right_product = right_s0 * $signed({1'b0, audio_level});
    wire signed [23:0] left_level = left_product >>> 15;
    wire signed [23:0] right_level = right_product >>> 15;
    wire signed [23:0] limit = $signed({9'd0, audio_level});
    wire left_high = left_level > limit;
    wire left_low = left_level < -limit;
    wire right_high = right_level > limit;
    wire right_low = right_level < -limit;
    wire signed [23:0] left_clip = limit_en && left_high ? limit : limit_en && left_low ? -limit : left_level;
    wire signed [23:0] right_clip = limit_en && right_high ? limit : limit_en && right_low ? -limit : right_level;

    logic signed [23:0] left_s1, right_s1;
    logic signed [15:0] pilot_sine, sub_sine, rds_sine, rds_shaped;

    wire [31:0] sub_phase = phase_s0 << 1;
    wire [31:0] rds_phase = phase_s0 + (phase_s0 << 1);

    synwave_sine_rom u_pilot (.clk(clk), .en(v0), .phase(phase_s0[31:20]), .out(pilot_sine));
    synwave_sine_rom u_sub (.clk(clk), .en(v0), .phase(sub_phase[31:20]), .out(sub_sine));
    synwave_sine_rom u_rds (.clk(clk), .en(v0), .phase(rds_phase[31:20]), .out(rds_sine));
    synwave_rds_mod u_bits (
        .clk(clk), .rst_n(rst_n), .take_bit(rds_bit_take), .bit_in(rds_bit), .en(v0),
        .position({cycle_s0, phase_s0[31:28]}), .shaped(rds_shaped)
    );

    // Stage 2: the products.
    wire signed [24:0] sum_lr = left_s1 + right_s1;
    wire signed [24:0] diff_lr = left_s1 - right_s1;
    wire signed [23:0] mid = sum_lr >>> 1;
    wire signed [23:0] side = diff_lr >>> 1;
    wire signed [39:0] side_product = side * sub_sine;
    wire signed [31:0] pilot_product = $signed({1'b0, pilot_level}) * pilot_sine;
    wire signed [31:0] rds_wave = rds_shaped * rds_sine;
    wire signed [15:0] rds_mixed = rds_wave >>> 15;
    wire signed [31:0] rds_product = rds_mixed * $signed({1'b0, rds_level});

    logic signed [25:0] mid_s2, side_s2, pilot_s2, rds_s2;

    // Stage 3: the sum and the final clamp.
    wire signed [25:0] total = mid_s2 + side_s2 + pilot_s2 + rds_s2;
    wire total_high = total > 26'sd32767;
    wire total_low = total < -26'sd32767;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            left_s1 <= 24'sd0;
            right_s1 <= 24'sd0;
            mid_s2 <= 26'sd0;
            side_s2 <= 26'sd0;
            pilot_s2 <= 26'sd0;
            rds_s2 <= 26'sd0;
            v1 <= 1'b0;
            v2 <= 1'b0;
            mpx <= 16'sd0;
            mpx_valid <= 1'b0;
            clipped <= 1'b0;
        end else begin
            v1 <= v0;
            v2 <= v1;
            mpx_valid <= v2;
            if (v0) begin
                left_s1 <= left_clip;
                right_s1 <= right_clip;
                if (limit_en && (left_high || left_low || right_high || right_low)) clipped <= 1'b1;
            end
            if (v1) begin
                mid_s2 <= mid;
                side_s2 <= stereo_en ? $signed(side_product >>> 15) : 26'sd0;
                pilot_s2 <= stereo_en ? $signed(pilot_product >>> 15) : 26'sd0;
                rds_s2 <= rds_en ? $signed(rds_product >>> 15) : 26'sd0;
            end
            if (v2) begin
                mpx <= total_high ? 16'sd32767 : total_low ? -16'sd32767 : total[15:0];
                if (total_high || total_low) clipped <= 1'b1;
            end
        end
    end
endmodule
