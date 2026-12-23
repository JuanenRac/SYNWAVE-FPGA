// =============================================================================
// SYNWAVE - rtl/synwave_sfn_release.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Releases frames at a chosen sample, for a single frequency network. It counts samples, notes on which sample each 1PPS
// falls (`pps_sample`, so that software can turn a time stamp into a `target_sample`) and pulses `frame_start` when the
// count reaches the target plus the delay of the site. It has one waiting frame. A frame whose moment has passed counts
// in `late_frames`, one further ahead than HORIZON in `early_frames`; neither is taken.
//
// The 1PPS is good when its edges are one second apart within PPS_TOL samples. A missing, repeated or displaced edge
// takes the lock away; LOCK_PPS good intervals in a row give it back. Without the lock it goes on for HOLDOVER_S seconds
// and then latches `cut`, which a new rise of `rearm` clears only while locked. `cut` is set after reset. It only takes
// away: `cut` low gives no permission to transmit, and it is not wired to the transmit guard in this repository.
// The times of a unit are given at build time. Left at zero it never locks and stays cut. In simulation only.
module synwave_sfn_release #(
    parameter int SAMPLES_PER_SECOND = 0,
    parameter int PPS_TOL            = 0,
    parameter int LOCK_PPS           = 0,
    parameter int HOLDOVER_S         = 0,
    parameter int HORIZON            = 0    // samples
) (
    input  logic        clk,            // one cycle is one sample
    input  logic        rst_n,
    input  logic        pps_in,         // asynchronous
    input  logic        rearm,
    input  logic [31:0] site_delay,     // samples; taken only while `cut` is set
    input  logic        frame_valid,
    input  logic [63:0] target_sample,
    output logic        frame_ready,
    output logic        frame_start,
    output logic [63:0] sample_count,
    output logic [63:0] pps_sample,
    output logic        locked,
    output logic        holdover,
    output logic        cut,
    output logic [31:0] late_frames,
    output logic [31:0] early_frames
);
    localparam [63:0] SECOND = SAMPLES_PER_SECOND;
    localparam [63:0] TOL = PPS_TOL;
    localparam [63:0] AHEAD = HORIZON;

    wire configured = (SAMPLES_PER_SECOND > 0) && (LOCK_PPS > 0) && (HORIZON > 0) && (PPS_TOL >= 0);

    logic [2:0]  pps_sync;
    wire         pps_edge = pps_sync[1] & ~pps_sync[2];
    logic        have_edge;
    logic [31:0] good;
    logic [63:0] held_since;    // samples since the lock was lost
    logic        rearm_was_low;
    logic        waiting;
    logic [63:0] start_at;
    logic [31:0] delay;

    wire [63:0] interval = sample_count - pps_sample;
    wire        good_interval = have_edge && interval + TOL >= SECOND && interval <= SECOND + TOL;
    wire        overdue = have_edge && !pps_edge && interval > SECOND + TOL;
    wire        bad_edge = pps_edge && have_edge && !good_interval;
    wire        expired = held_since >= HOLDOVER_S * SECOND;
    wire [63:0] offered_at = target_sample + {32'd0, delay};

    assign frame_ready = ~waiting;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pps_sync <= 3'b000;
            sample_count <= 64'd0;
            pps_sample <= 64'd0;
            have_edge <= 1'b0;
            good <= 32'd0;
            locked <= 1'b0;
            holdover <= 1'b0;
            held_since <= 64'd0;
            cut <= 1'b1;
            rearm_was_low <= 1'b0;
            waiting <= 1'b0;
            start_at <= 64'd0;
            delay <= 32'd0;
            frame_start <= 1'b0;
            late_frames <= 32'd0;
            early_frames <= 32'd0;
        end else begin
            pps_sync <= {pps_sync[1:0], pps_in};
            sample_count <= sample_count + 64'd1;
            rearm_was_low <= ~rearm;

            if (pps_edge) begin
                pps_sample <= sample_count;
                have_edge <= 1'b1;
            end else if (overdue) begin
                have_edge <= 1'b0;
            end
            if (bad_edge || overdue) begin
                good <= 32'd0;
                locked <= 1'b0;
                if (locked) begin
                    holdover <= 1'b1;
                    held_since <= 64'd0;
                end
            end else if (pps_edge && good_interval && configured) begin
                if (good < LOCK_PPS) good <= good + 32'd1;
                if (good + 32'd1 >= LOCK_PPS) begin
                    locked <= 1'b1;
                    holdover <= 1'b0;
                    held_since <= 64'd0;
                end
            end
            if (holdover && !locked) begin
                if (expired) holdover <= 1'b0;
                else held_since <= held_since + 64'd1;
            end

            if (!locked && !(holdover && !expired)) cut <= 1'b1;
            else if (locked && rearm && rearm_was_low && !bad_edge && !overdue) cut <= 1'b0;

            if (cut) delay <= site_delay;

            frame_start <= 1'b0;
            if (waiting && sample_count >= start_at) begin
                waiting <= 1'b0;
                frame_start <= ~cut;
            end else if (frame_valid && !waiting) begin
                if (offered_at <= sample_count) late_frames <= late_frames + 32'd1;
                else if (offered_at - sample_count > AHEAD) early_frames <= early_frames + 32'd1;
                else begin
                    waiting <= 1'b1;
                    start_at <= offered_at;
                end
            end
        end
    end
endmodule
