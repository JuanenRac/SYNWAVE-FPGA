// =============================================================================
// SYNWAVE - tb/synwave_status_regs_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

module synwave_status_regs_tb;
    // Short gate and short "second" so that the simulation is quick. One cycle of the gate is 48 828 units (4.9 ppm).
    localparam int GATE = 20_000;
    localparam int PPS_CYCLES = 5000;
    localparam int SETTLE = 50;
    localparam real MEAS_PERIOD = 9.766;   // ns, about 102.4 MHz
    localparam int TOLERANCE = 110_000;    // two cycles of the gate

    logic clk = 1'b0, meas_clk = 1'b0, meas_runs = 1'b1;
    logic rst_n = 1'b0, meas_rst_n = 1'b0;
    logic ref10m = 1'b0, pps = 1'b0;
    logic ref_on = 1'b0, pps_on = 1'b0;
    real  ref_period = 100.0;              // ns
    int   pps_period = PPS_CYCLES;         // cycles of the measurement clock
    logic mute_requested = 1'b1, mute_fb = 1'b0, detector_ready = 1'b0;
    logic loop_ok = 1'b0, cut_latched = 1'b0, rf_permit_fb = 1'b0;
    logic [11:0] addr = 12'h000;
    logic [31:0] rdata;
    logic        hit;
    logic [31:0] value;
    logic [31:0] inhibit_reason = 32'd0, level_ceiling = 32'd0;
    logic        ref_valid;
    logic [31:0] aged_rdata;
    logic [15:0] age_first;

    synwave_status_regs #(
        .GATE_PERIODS(GATE), .LIMIT_PPM(200), .PPS_CYCLES(PPS_CYCLES), .STALE_CYCLES(100), .SETTLE_CYCLES(SETTLE)
    ) dut (
        .clk(clk), .rst_n(rst_n), .meas_clk(meas_clk), .meas_rst_n(meas_rst_n), .ref10m_in(ref10m), .pps_in(pps),
        .mute_requested(mute_requested), .mute_fb(mute_fb), .detector_ready(detector_ready), .loop_ok(loop_ok),
        .cut_latched(cut_latched), .rf_permit_fb(rf_permit_fb), .inhibit_reason(inhibit_reason), .level_ceiling(level_ceiling), .addr(addr), .rdata(rdata), .hit(hit),
        .ref_valid(ref_valid)
    );

    // The same inputs with a gate of 10 s and a "second" of one cycle, to see the age count and stop at its top.
    synwave_status_regs #(
        .GATE_PERIODS(GATE), .LIMIT_PPM(200), .PPS_CYCLES(PPS_CYCLES), .STALE_CYCLES(100), .SETTLE_CYCLES(SETTLE),
        .GATE_SECONDS(10), .AGE_CYCLES(1)
    ) aged (
        .clk(clk), .rst_n(rst_n), .meas_clk(meas_clk), .meas_rst_n(meas_rst_n), .ref10m_in(ref10m), .pps_in(pps),
        .mute_requested(mute_requested), .mute_fb(mute_fb), .detector_ready(detector_ready), .loop_ok(loop_ok),
        .cut_latched(cut_latched), .rf_permit_fb(rf_permit_fb), .inhibit_reason(32'd0), .level_ceiling(32'd0), .addr(addr),
        .rdata(aged_rdata), .hit(), .ref_valid()
    );

    always #2.5 clk = ~clk;
    always #(MEAS_PERIOD / 2.0) if (meas_runs) meas_clk = ~meas_clk;
    always begin
        #(ref_period / 2.0);
        ref10m = ref_on & ~ref10m;
    end
    always begin
        if (pps_on) begin
            pps = 1'b1;
            #(10.0 * MEAS_PERIOD) pps = 1'b0;
            #((pps_period - 10) * MEAS_PERIOD);
        end else #(MEAS_PERIOD);
    end

    task read(input logic [11:0] offset);
        @(negedge clk) addr = offset;
        @(negedge clk) value = rdata;
    endtask

    task expect_reg(input logic [11:0] offset, input logic [31:0] expected, input string what);
        read(offset);
        if (value !== expected) $fatal(1, "%s: register %h reads %h, expected %h", what, offset, value, expected);
    endtask

    task measure_cycles(input int count);
        repeat (count) @(negedge meas_clk);
    endtask

    // Long enough to be seen present and to finish two gates.
    task two_gates;
        #(2.2 * GATE * ref_period);
    endtask

    task expect_error(input string what);
        real exact;
        int  got;
        exact = (10.24 * MEAS_PERIOD / ref_period - 1.0) * 1.0e10;
        expect_reg(12'h068, 32'h0000_0003, what);
        read(12'h06C);
        got = $signed(value);
        if (got - exact > TOLERANCE || exact - got > TOLERANCE) $fatal(1, "%s: REF_ERROR %0d, expected %0d", what, got, $rtoi(exact));
        $display("%s: REF_ERROR %0d, exact %0d", what, got, $rtoi(exact));
    endtask

    initial begin
        #100;
        @(negedge clk) rst_n = 1'b1;
        @(negedge meas_clk) meas_rst_n = 1'b1;
        #200;

        // Nothing connected: everything reads "no".
        expect_reg(12'h068, 32'd0, "no reference");
        expect_reg(12'h06C, 32'd0, "no reference");
        expect_reg(12'h05C, 32'h0000_0001, "mute requested, nothing read back");
        if (hit !== 1'b1) $fatal(1, "0x5C is not decoded");
        expect_reg(12'h060, 32'd0, "an offset of another module");
        if (hit !== 1'b0) $fatal(1, "0x60 is decoded");

        // Present comes before the first measurement.
        ref_on = 1'b1;
        #5000;
        expect_reg(12'h068, 32'h0000_0001, "present, not yet measured");
        expect_reg(12'h06C, 32'd0, "no error before a measurement");
        two_gates;
        expect_error("near nominal");

        // While valid, REF_STATUS carries the length of the gate and the age of the measurement, which stops at its top.
        @(posedge aged.meter.updated);
        #100_000 read(12'h068);
        if (aged_rdata[15:0] !== 16'h0A03) $fatal(1, "gate time of REF_STATUS: %h", aged_rdata);
        age_first = aged_rdata[31:16];
        if (age_first < 16'd9000 || age_first > 16'd11000) $fatal(1, "age of the measurement: %0d", age_first);
        #1_000_000 read(12'h068);
        if (aged_rdata[31:16] !== 16'hFFFF) $fatal(1, "the age does not stop at its top: %h", aged_rdata);

        // INHIBIT_REASON is read through.
        inhibit_reason = 32'h0000_0A41;
        repeat (4) @(negedge clk);
        expect_reg(12'h058, 32'h0000_0A41, "inhibit reason");

        // LEVEL_CEILING is read through, and only reads.
        expect_reg(12'h070, 32'd0, "no ceiling");
        level_ceiling = 32'h8000_0000;
        repeat (6) @(negedge clk);
        expect_reg(12'h070, 32'h8000_0000, "level ceiling");

        ref_period = 99.990;
        two_gates;
        two_gates;
        expect_error("faster reference");

        ref_period = 100.013;
        two_gates;
        two_gates;
        expect_error("slower reference");
        read(12'h06C);
        if (value[31] !== 1'b1) $fatal(1, "a slower reference must give a negative error");

        // Too far off to be a reference: present, never valid.
        ref_period = 99.900;
        two_gates;
        two_gates;
        expect_reg(12'h068, 32'h0000_0001, "reference out of range");
        expect_reg(12'h06C, 32'd0, "reference out of range");

        // Another frequency altogether.
        ref_period = 200.0;
        #5000;
        expect_reg(12'h068, 32'd0, "5 MHz");

        // Loss clears the measurement at once, and it needs a whole new gate to come back.
        ref_period = 100.0;
        two_gates;
        expect_error("back");
        ref_on = 1'b0;
        #1000;
        expect_reg(12'h068, 32'd0, "reference lost");
        expect_reg(12'h06C, 32'd0, "reference lost");
        ref_on = 1'b1;
        #5000;
        expect_reg(12'h068, 32'h0000_0001, "returned, not yet measured again");
        two_gates;
        expect_error("returned");

        // One missing period is enough to discard the measurement.
        @(negedge ref10m) ref_on = 1'b0;
        @(negedge meas_clk);
        #100 ref_on = 1'b1;
        #1000;
        read(12'h068);
        if (value[1] !== 1'b0) $fatal(1, "a missing period left the measurement valid");

        // A stopped measurement clock must not leave the last value on show.
        two_gates;
        expect_error("before the clock stops");
        meas_runs = 1'b0;
        #1000;
        expect_reg(12'h068, 32'd0, "measurement clock stopped");
        expect_reg(12'h06C, 32'd0, "measurement clock stopped");
        meas_runs = 1'b1;
        two_gates;
        two_gates;
        expect_error("measurement clock back");

        // 1PPS: one edge is not enough, a wrong period does not count, and it goes away when overdue.
        ref_on = 1'b0;
        pps_on = 1'b1;
        measure_cycles(100);
        expect_reg(12'h068, 32'd0, "one 1PPS edge");
        measure_cycles(2 * PPS_CYCLES);
        expect_reg(12'h068, 32'h0000_0004, "1PPS present");
        pps_period = PPS_CYCLES / 2;
        measure_cycles(3 * PPS_CYCLES);
        expect_reg(12'h068, 32'd0, "1PPS with the wrong period");
        pps_period = PPS_CYCLES;
        measure_cycles(3 * PPS_CYCLES);
        expect_reg(12'h068, 32'h0000_0004, "1PPS back");
        pps_on = 1'b0;
        measure_cycles(2 * PPS_CYCLES);
        expect_reg(12'h068, 32'd0, "1PPS overdue");

        // MUTE_FEEDBACK: the read-back counts only with the detector powered and after the settle time.
        mute_fb = 1'b1;
        #1000;
        expect_reg(12'h05C, 32'h0000_0001, "detector not ready");
        detector_ready = 1'b1;
        #100;
        expect_reg(12'h05C, 32'h0000_0001, "not settled");
        #1000;
        expect_reg(12'h05C, 32'h0000_0007, "mute requested and read back");
        mute_requested = 1'b0;
        #50;
        expect_reg(12'h05C, 32'h0000_0000, "request changed: the reading is not valid yet");
        #1000;
        expect_reg(12'h05C, 32'h0000_0006, "read back silent although not requested");
        mute_fb = 1'b0;
        #1000;
        expect_reg(12'h05C, 32'h0000_0004, "not muted");
        loop_ok = 1'b1;
        #100;
        expect_reg(12'h05C, 32'h0000_000C, "loop closed");
        cut_latched = 1'b1;
        #100;
        expect_reg(12'h05C, 32'h0000_001C, "cut latched");
        rf_permit_fb = 1'b1;
        #100;
        expect_reg(12'h05C, 32'h0000_003C, "permission present");
        detector_ready = 1'b0;
        #100;
        expect_reg(12'h05C, 32'h0000_0038, "detector lost");

        $display("synwave_status_regs: PASS");
        $finish;
    end

    initial begin
        #100_000_000 $fatal(1, "time limit");
    end
endmodule
