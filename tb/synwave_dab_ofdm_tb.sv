// =============================================================================
// SYNWAVE - tb/synwave_dab_ofdm_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// One whole transmission frame, sample by sample against the floating-point reference written by tb/run_dsp_sim.py, then the
// start of a second one taken at a fixed pace: no gap once it has begun, and silence while transmission is not enabled.
module synwave_dab_ofdm_tb;
    localparam integer FRAME = 196608;
    localparam integer PACED = 2656 + 4 * 2552;
    localparam integer PACE = 24;       // clocks per sample

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic tx_enable = 1'b1;
    logic start = 1'b0;
    logic out_ready = 1'b0;
    logic busy, din_valid, din_ready, out_valid, clipped;
    logic [1:0] din;
    logic signed [15:0] out_i, out_q;

    logic [1:0]  stimulus [0:75*1536-1];
    logic [31:0] expected [0:FRAME-1];
    integer tolerance, out_file, ticks = 0, given = 0, got = 0, worst = 0;
    logic paced = 1'b0;
    reg [2047:0] path;

    synwave_dab_ofdm dut (
        .clk(clk), .rst_n(rst_n), .tx_enable(tx_enable), .start(start), .busy(busy), .din_valid(din_valid), .din_ready(din_ready),
        .din(din), .out_valid(out_valid), .out_ready(out_ready), .out_i(out_i), .out_q(out_q), .clipped(clipped)
    );

    always #5 clk = ~clk;

    // The source holds back now and then.
    assign din_valid = ticks % 7 != 3 && given < 75 * 1536;
    assign din = stimulus[given];
    always @(posedge clk) begin
        ticks <= ticks + 1;
        if (din_ready && din_valid) given <= given + 1;
    end

    function integer distance(input integer a, input integer b);
        distance = a > b ? a - b : b - a;
    endfunction

    task sample_check;
        integer error_i, error_q;
        begin
            if (got >= FRAME) $fatal(1, "more samples than a frame");
            if (!tx_enable) begin
                if (out_i !== 16'sd0 || out_q !== 16'sd0) $fatal(1, "sample %0d: not silent while muted", got);
            end else begin
                if (^{out_i, out_q} === 1'bx) $fatal(1, "sample %0d is unknown", got);
                error_i = distance(out_i, $signed(expected[got][31:16]));
                error_q = distance(out_q, $signed(expected[got][15:0]));
                if (error_i > tolerance || error_q > tolerance)
                    $fatal(1, "sample %0d: %0d %0d, the reference is %0d %0d", got, out_i, out_q,
                           $signed(expected[got][31:16]), $signed(expected[got][15:0]));
                if (error_i > worst) worst = error_i;
                if (error_q > worst) worst = error_q;
                if (got < 2656 && (out_i !== 16'sd0 || out_q !== 16'sd0)) $fatal(1, "sample %0d: the null symbol is not null", got);
            end
        end
    endtask

    task begin_frame;
        begin
            rst_n = 1'b0;
            out_ready = 1'b0;
            repeat (4) @(negedge clk);
            rst_n = 1'b1;
            given = 0;
            got = 0;
            repeat (20) @(negedge clk);
            if (busy !== 1'b0 || out_valid !== 1'b0 || din_ready !== 1'b0 || out_i !== 16'sd0 || out_q !== 16'sd0)
                $fatal(1, "not idle before start");
            start = 1'b1;
            @(negedge clk);
            start = 1'b0;
        end
    endtask

    integer wait_clocks;

    initial begin
        #500_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    initial begin
        if (!$value$plusargs("tol=%d", tolerance)) $fatal(1, "missing +tol");
        if (!$value$plusargs("stim=%s", path)) $fatal(1, "missing +stim");
        $readmemh(path, stimulus);
        if (!$value$plusargs("exp=%s", path)) $fatal(1, "missing +exp");
        $readmemh(path, expected);
        if (!$value$plusargs("out=%s", path)) $fatal(1, "missing +out");
        out_file = $fopen(path, "w");

        // A whole frame, taken as fast as it comes.
        begin_frame;
        out_ready = 1'b1;
        wait_clocks = 0;
        while (got < FRAME) begin
            #1;
            if (out_valid) begin
                sample_check;
                $fdisplay(out_file, "%0d %0d", out_i, out_q);
                got = got + 1;
                wait_clocks = 0;
            end else wait_clocks = wait_clocks + 1;
            if (wait_clocks > 200000) $fatal(1, "stalled after %0d samples", got);
            @(negedge clk);
        end
        $fclose(out_file);
        repeat (100) @(negedge clk);
        if (out_valid !== 1'b0 || busy !== 1'b0) $fatal(1, "still sending after the frame");
        if (given != 75 * 1536) $fatal(1, "took %0d pairs of bits", given);
        if (clipped !== 1'b0) $fatal(1, "the output was clipped");
        $display("frame of %0d samples, largest difference %0d LSB (limit %0d)", got, worst, tolerance);

        // The start of a second frame at a fixed pace; the third symbol after the null is muted.
        begin_frame;
        while (!out_valid) @(negedge clk);
        while (got < PACED) begin
            tx_enable = !(got >= 2656 + 2 * 2552 && got < 2656 + 3 * 2552);
            out_ready = 1'b1;
            #1;
            if (!out_valid) $fatal(1, "gap at sample %0d of the paced frame", got);
            sample_check;
            got = got + 1;
            @(negedge clk);
            out_ready = 1'b0;
            repeat (PACE - 1) @(negedge clk);
        end
        $display("PASS synwave_dab_ofdm_tb");
        $finish;
    end
endmodule
