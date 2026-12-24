// =============================================================================
// SYNWAVE - tb/synwave_eco_out_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The double data rate bus as a converter would latch it: every sample back with I on the frame edge, zeros while muted,
// and the test pattern only while muted.
module synwave_eco_out_tb;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic mute = 1'b1;
    logic test_en = 1'b0;
    logic in_valid = 1'b0;
    logic [63:0] test_words = {16'h5A5A, 16'hA5A5, 16'h1234, 16'hFEDC};
    logic [15:0] in_i = 16'd0, in_q = 16'd0;
    logic out_valid, frame_rise, frame_fall, testing;
    logic [15:0] d_rise, d_fall;

    synwave_eco_out dut (
        .clk(clk), .rst_n(rst_n), .mute(mute), .test_en(test_en), .test_words(test_words), .in_valid(in_valid), .in_i(in_i),
        .in_q(in_q), .out_valid(out_valid), .d_rise(d_rise), .d_fall(d_fall), .frame_rise(frame_rise),
        .frame_fall(frame_fall), .testing(testing)
    );

    always #5 clk = ~clk;

    initial begin
        #1_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    task check(input logic valid, input logic [15:0] i, input logic [15:0] q, input logic test_mode);
        if (out_valid !== valid || d_rise !== i || d_fall !== q || testing !== test_mode || frame_rise !== valid ||
            frame_fall !== 1'b0)
            $fatal(1, "at %0t: %b %h %h %b %b", $time, out_valid, d_rise, d_fall, testing, frame_rise);
    endtask

    integer t;
    logic [31:0] random;
    initial begin
        repeat (3) @(negedge clk);
        check(1'b0, 16'd0, 16'd0, 1'b0);
        rst_n = 1'b1;
        random = 32'h1234ABCD;
        for (t = 0; t < 2000; t = t + 1) begin
            random = random ^ (random << 13);
            random = random ^ (random >> 17);
            random = random ^ (random << 5);
            {in_i, in_q} = random;
            in_valid = t % 9 != 4;
            mute = t >= 1000 && t < 1200;
            test_en = t >= 1600;  // not muted: the pattern is refused
            @(negedge clk);
            check(in_valid, mute || !in_valid ? 16'd0 : in_i, mute || !in_valid ? 16'd0 : in_q, 1'b0);
        end
        mute = 1'b1;
        test_en = 1'b1;
        in_valid = 1'b0;
        for (t = 0; t < 8; t = t + 1) begin
            @(negedge clk);
            if (t % 2 == 0) check(1'b1, 16'h1234, 16'hFEDC, 1'b1);
            else check(1'b1, 16'h5A5A, 16'hA5A5, 1'b1);
        end
        mute = 1'b0;
        @(negedge clk);
        check(1'b0, 16'd0, 16'd0, 1'b0);
        $display("PASS synwave_eco_out_tb");
        $finish;
    end
endmodule
