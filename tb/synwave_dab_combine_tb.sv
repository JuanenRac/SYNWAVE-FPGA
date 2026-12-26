// =============================================================================
// SYNWAVE - tb/synwave_dab_combine_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The four ensembles side by side (interpolation, oscillators, sum) against the integer model, sample by sample: first
// one output at a time with changing controls, late channels and channels switched off, then back to back.
module synwave_dab_combine_tb;
    localparam integer SAMPLES = 6000, SINGLE = 3600;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic safe_ok = 1'b1;
    logic run = 1'b0;
    logic sample_en = 1'b0;
    logic [17:0] sum_gain = 18'd0;
    logic [3:0] channel_enable = 4'd0, in_valid = 4'd0;
    logic [3:0] in_ready;
    logic [71:0] gain = 72'd0;
    logic [191:0] phase_inc = 192'd0;
    logic [63:0] in_i = 64'd0, in_q = 64'd0;
    logic out_valid;
    logic signed [15:0] out_i, out_q;
    logic [31:0] clip_count, limit_count;

    synwave_dab_combine dut (
        .clk(clk), .rst_n(rst_n), .safe_ok(safe_ok), .run(run), .sum_gain(sum_gain), .channel_enable(channel_enable),
        .gain(gain), .phase_inc(phase_inc), .in_valid(in_valid), .in_ready(in_ready), .in_i(in_i), .in_q(in_q),
        .sample_en(sample_en), .out_valid(out_valid), .out_i(out_i), .out_q(out_q), .clip_count(clip_count),
        .limit_count(limit_count)
    );

    always #5 clk = ~clk;

    initial begin
        #10_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    logic [415:0] stimulus [0:SAMPLES-1];
    logic [63:0]  expected [0:SAMPLES-1];
    integer t, k, late = 0, got = 0;
    logic streaming = 1'b0;
    reg [2047:0] directory;

    task automatic load(input integer n);
        {safe_ok, run, channel_enable, sum_gain, gain, phase_inc, in_i, in_q} = stimulus[n];
    endtask

    task automatic check(input integer n);
        if (out_i !== $signed(expected[n][63:48]) || out_q !== $signed(expected[n][47:32])
            || clip_count !== {16'd0, expected[n][31:16]})
            $fatal(1, "sample %0d: %0d %0d %0d clipped, the model says %0d %0d %0d", n, out_i, out_q, clip_count,
                   $signed(expected[n][63:48]), $signed(expected[n][47:32]), expected[n][31:16]);
    endtask

    always @(posedge clk) begin
        if (streaming && out_valid) begin
            check(got);
            got = got + 1;
        end
    end

    initial begin
        if (!$value$plusargs("dir=%s", directory)) $fatal(1, "missing +dir");
        $readmemh($sformatf("%0s/combine_in.hex", directory), stimulus);
        $readmemh($sformatf("%0s/combine_exp.hex", directory), expected);
        repeat (4) @(negedge clk);
        rst_n = 1'b1;

        // Out of reset with everything at its factory value: samples of zero.
        sample_en = 1'b1;
        repeat (3) @(negedge clk);
        if (out_i !== 16'sd0 || out_q !== 16'sd0) $fatal(1, "sound out of reset");
        sample_en = 1'b0;
        rst_n = 1'b0;
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        for (t = 0; t < SINGLE; t = t + 1) begin
            load(t);
            if (!safe_ok) begin
                #1;
                if (out_i !== 16'sd0 || out_q !== 16'sd0) $fatal(1, "sample %0d: the cut waits for the clock", t);
            end
            if (t % 6 == 0 && t % 90 == 12 && channel_enable != 4'd0) begin
                // One enabled channel is late: nothing is made and no other enabled channel is taken.
                in_valid = 4'hF;
                in_valid[channel_enable[0] ? 0 : 1] = 1'b0;
                sample_en = 1'b1;
                for (k = 0; k < 5; k = k + 1) begin
                    #1;
                    if (in_ready !== ~channel_enable) $fatal(1, "sample %0d: ready %b while a channel is late", t, in_ready);
                    @(negedge clk);
                    if (k > 2 && out_valid !== 1'b0) $fatal(1, "sample %0d: a sample without a channel", t);
                end
                late = late + 1;
            end
            in_valid = 4'hF;
            sample_en = 1'b1;
            #1;
            if (in_ready !== (t % 6 == 0 ? 4'hF : ~channel_enable)) $fatal(1, "sample %0d: ready %b", t, in_ready);
            @(negedge clk);
            sample_en = 1'b0;
            repeat (2) @(negedge clk);
            if (out_valid !== 1'b1) $fatal(1, "sample %0d: no output", t);
            check(t);
            if (limit_count !== {16'd0, expected[t][15:0]})
                $fatal(1, "sample %0d: %0d limited, the model says %0d", t, limit_count, expected[t][15:0]);
        end

        @(negedge clk);
        got = SINGLE;
        streaming = 1'b1;
        for (t = SINGLE; t < SAMPLES; t = t + 1) begin
            load(t);
            in_valid = 4'hF;
            sample_en = 1'b1;
            @(negedge clk);
        end
        sample_en = 1'b0;
        repeat (8) @(negedge clk);
        if (got != SAMPLES) $fatal(1, "%0d samples out", got);
        if (limit_count !== {16'd0, expected[SAMPLES-1][15:0]}) $fatal(1, "limited at the end");
        $display("%0d samples equal to the model, %0d clipped, %0d limited, %0d late inputs", SAMPLES, clip_count, limit_count,
                 late);
        $display("PASS synwave_dab_combine_tb");
        $finish;
    end
endmodule
