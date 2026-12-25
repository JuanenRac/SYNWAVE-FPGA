// =============================================================================
// SYNWAVE - rtl/synwave_ref_meter.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Measures the external 10 MHz against `clk`, which is derived from the internal OCXO. It only measures: it has no clock
// output and no clock select, so the DAC keeps running from the OCXO whatever happens to the external reference. Software
// reads the result and trims the OCXO slowly.
//
// `error` = (f_external - f_ocxo) / f_ocxo in units of 0.1 ppb, positive when the external reference is the faster one.
// It counts `clk` cycles over GATE_PERIODS periods of the reference, so one cycle is one part in
// CLK_HZ * GATE_PERIODS / REF_HZ. A missing, extra or late edge aborts the gate and clears `valid` at once; a result further
// than LIMIT_PPM from zero is not a usable reference and is not reported as valid.
module synwave_ref_meter #(
    parameter int CLK_HZ = 102_400_000,
    parameter int REF_HZ = 10_000_000,
    parameter int GATE_PERIODS = 100_000_000,  // CLK_HZ * GATE_PERIODS / REF_HZ must be a whole number
    parameter int LIMIT_PPM = 100,
    parameter int MIN_PERIOD = 8,              // accepted `clk` cycles between two rising edges of the reference
    parameter int MAX_PERIOD = 13,
    parameter int PRESENT_PERIODS = 16,        // good periods in a row before the reference counts as present
    parameter int PPS_CYCLES = CLK_HZ,         // `clk` cycles of one second
    parameter int PPS_TOL_PPM = 1000
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               ref10m_in,      // asynchronous
    input  logic               pps_in,         // asynchronous
    output logic               present,
    output logic               valid,
    output logic               pps_present,
    output logic signed [31:0] error,
    output logic               updated         // one `clk`: a gate has just given its result
);
    localparam [63:0] GATE_64 = GATE_PERIODS;
    localparam [63:0] CLK_64 = CLK_HZ;
    localparam [63:0] REF_64 = REF_HZ;
    localparam [63:0] EXPECTED = GATE_64 * CLK_64 / REF_64;          // cycles of a gate at zero error
    localparam [63:0] SCALE = ((64'd10_000_000_000 << 16) + EXPECTED / 2) / EXPECTED; // 0.1 ppb per cycle, 16 fraction bits
    localparam [63:0] LIMIT_64 = LIMIT_PPM;
    localparam [63:0] LIMIT = EXPECTED * LIMIT_64 / 64'd1_000_000;   // cycles
    localparam [63:0] PPS_64 = PPS_CYCLES;
    localparam [63:0] TOL_64 = PPS_TOL_PPM;
    localparam [63:0] PPS_MIN = PPS_64 - PPS_64 * TOL_64 / 64'd1_000_000;
    localparam [63:0] PPS_MAX = PPS_64 + PPS_64 * TOL_64 / 64'd1_000_000;

    logic [2:0] ref_sync, pps_sync;
    wire ref_edge = ref_sync[1] & ~ref_sync[2];
    wire pps_edge = pps_sync[1] & ~pps_sync[2];

    logic [31:0] since;       // cycles since the last reference edge
    logic [31:0] good;        // good periods in a row
    logic        have_edge;
    wire  [31:0] interval = since + 32'd1;
    wire         good_period = have_edge && interval >= MIN_PERIOD && interval <= MAX_PERIOD;
    // The reference is lost the moment a period is wrong or overdue.
    wire         lost = ref_edge ? (have_edge && !good_period) : (have_edge && since >= MAX_PERIOD - 1);

    logic        running;
    logic [31:0] periods;
    logic [63:0] cycles;
    logic        gate_done, scale_done, in_range;
    logic signed [63:0] diff, scaled;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ref_sync <= 3'b000;
            since <= 32'd0;
            good <= 32'd0;
            have_edge <= 1'b0;
            present <= 1'b0;
        end else begin
            ref_sync <= {ref_sync[1:0], ref10m_in};
            if (ref_edge) since <= 32'd0;
            else if (since < MAX_PERIOD) since <= since + 32'd1;
            if (ref_edge) have_edge <= 1'b1;
            else if (lost) have_edge <= 1'b0;
            if (lost) begin
                good <= 32'd0;
                present <= 1'b0;
            end else if (ref_edge && good_period) begin
                if (good < PRESENT_PERIODS) good <= good + 32'd1;
                if (good >= PRESENT_PERIODS - 1) present <= 1'b1;
            end
        end
    end

    // One gate follows the other without a gap; the result is scaled in two further stages.
    always_ff @(posedge clk) begin
        if (!rst_n || lost) begin
            running <= 1'b0;
            periods <= 32'd0;
            cycles <= 64'd0;
            gate_done <= 1'b0;
            scale_done <= 1'b0;
            updated <= 1'b0;
            in_range <= 1'b0;
            diff <= 64'sd0;
            scaled <= 64'sd0;
            valid <= 1'b0;
            error <= 32'sd0;
        end else begin
            gate_done <= 1'b0;
            if (running) cycles <= cycles + 64'd1;
            if (ref_edge && present) begin
                if (!running) begin
                    running <= 1'b1;
                    periods <= 32'd0;
                    cycles <= 64'd0;
                end else if (periods == GATE_PERIODS - 1) begin
                    // More cycles than expected means a slower reference.
                    diff <= $signed(EXPECTED) - $signed(cycles + 64'd1);
                    gate_done <= 1'b1;
                    periods <= 32'd0;
                    cycles <= 64'd0;
                end else begin
                    periods <= periods + 32'd1;
                end
            end

            scale_done <= gate_done;
            updated <= scale_done;
            if (gate_done) begin
                in_range <= diff <= $signed(LIMIT) && diff >= -$signed(LIMIT);
                scaled <= diff * $signed(SCALE) + 64'sd32768;
            end
            if (scale_done) begin
                valid <= in_range;
                error <= in_range ? scaled[47:16] : 32'sd0;
            end
        end
    end

    // External 1PPS: present once two edges are one second apart, gone as soon as one is overdue.
    logic [63:0] pps_since;
    logic        pps_have_edge;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pps_sync <= 3'b000;
            pps_since <= 64'd0;
            pps_have_edge <= 1'b0;
            pps_present <= 1'b0;
        end else begin
            pps_sync <= {pps_sync[1:0], pps_in};
            if (pps_edge) begin
                pps_since <= 64'd0;
                pps_have_edge <= 1'b1;
                pps_present <= pps_have_edge && pps_since + 64'd1 >= PPS_MIN && pps_since + 64'd1 <= PPS_MAX;
            end else if (pps_since >= PPS_MAX) begin
                pps_have_edge <= 1'b0;
                pps_present <= 1'b0;
            end else begin
                pps_since <= pps_since + 64'd1;
            end
        end
    end
endmodule
