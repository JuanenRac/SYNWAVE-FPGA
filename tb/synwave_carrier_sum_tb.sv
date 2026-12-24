// =============================================================================
// SYNWAVE - tb/synwave_carrier_sum_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Sum, gains, ramp, saturation and mute, sample by sample against the integer model, with idle clocks in between.
module synwave_carrier_sum_tb;
    localparam integer SAMPLES = 6000;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic safe_ok = 1'b1;
    logic run = 1'b0;
    logic in_valid = 1'b0;
    logic [17:0] sum_gain = 18'd0;
    logic [71:0] gain = 72'd0;
    logic [63:0] in_i = 64'd0, in_q = 64'd0;
    logic out_valid;
    logic signed [15:0] out_i, out_q;
    logic [31:0] clip_count;

    synwave_carrier_sum dut (
        .clk(clk), .rst_n(rst_n), .safe_ok(safe_ok), .run(run), .sum_gain(sum_gain), .gain(gain), .in_valid(in_valid),
        .in_i(in_i), .in_q(in_q), .out_valid(out_valid), .out_i(out_i), .out_q(out_q), .clip_count(clip_count)
    );

    always #5 clk = ~clk;

    initial begin
        #10_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    logic [219:0] stimulus [0:SAMPLES-1];
    logic [35:0]  expected [0:SAMPLES-1];
    integer t, clipped = 0;
    reg [2047:0] directory;

    initial begin
        if (!$value$plusargs("dir=%s", directory)) $fatal(1, "missing +dir");
        $readmemh($sformatf("%0s/sum_in.hex", directory), stimulus);
        $readmemh($sformatf("%0s/sum_exp.hex", directory), expected);
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        for (t = 0; t < SAMPLES; t = t + 1) begin
            {safe_ok, run, sum_gain, gain, in_i, in_q} = stimulus[t];
            #1;
            if (!safe_ok && (out_i !== 16'sd0 || out_q !== 16'sd0)) $fatal(1, "sample %0d: the cut waits for the clock", t);
            if (t % 7 == 3) begin
                in_valid = 1'b0;
                @(negedge clk);
                if (out_valid !== 1'b0) $fatal(1, "sample %0d: valid on an idle clock", t);
            end
            in_valid = 1'b1;
            @(negedge clk);
            clipped = clipped + expected[t][32];
            if (out_valid !== 1'b1 || out_i !== $signed(expected[t][31:16]) || out_q !== $signed(expected[t][15:0]))
                $fatal(1, "sample %0d: %0d %0d, the model says %0d %0d", t, out_i, out_q,
                       $signed(expected[t][31:16]), $signed(expected[t][15:0]));
            if (clip_count !== clipped) $fatal(1, "sample %0d: %0d clipped, the model says %0d", t, clip_count, clipped);
        end
        $display("%0d samples equal to the model, %0d of them saturated", SAMPLES, clipped);
        $display("PASS synwave_carrier_sum_tb");
        $finish;
    end
endmodule
