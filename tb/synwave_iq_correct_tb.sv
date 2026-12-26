// =============================================================================
// SYNWAVE - tb/synwave_iq_correct_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// synwave_iq_correct against the integer model of tb/model/iq_cal_model.py, clock by clock, on the random cases of
// <dir>/iq_cases.hex: loads, refused sets, the correction off, the mute, gaps and saturation.
module synwave_iq_correct_tb;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic mute = 1'b0, load = 1'b0, enable_in = 1'b0, in_valid = 1'b0;
    logic [17:0] gain_i_in = 18'd0, gain_q_in = 18'd0;
    logic signed [17:0] cross_in = 18'sd0;
    logic signed [15:0] dc_i_in = 16'sd0, dc_q_in = 16'sd0, in_i = 16'sd0, in_q = 16'sd0;
    logic out_valid, active;
    logic signed [15:0] out_i, out_q;
    logic [15:0] refused;
    logic [31:0] clip_count;

    synwave_iq_correct dut (
        .clk(clk), .rst_n(rst_n), .mute(mute), .load(load), .enable_in(enable_in), .gain_i_in(gain_i_in),
        .gain_q_in(gain_q_in), .cross_in(cross_in), .dc_i_in(dc_i_in), .dc_q_in(dc_q_in), .in_valid(in_valid),
        .in_i(in_i), .in_q(in_q), .out_valid(out_valid), .out_i(out_i), .out_q(out_q), .active(active),
        .refused(refused), .clip_count(clip_count)
    );

    always #5 clk = ~clk;

    initial begin
        #10_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    integer file, count, cases = 0;
    integer v [0:16];
    reg [2047:0] directory;

    initial begin
        if (!$value$plusargs("dir=%s", directory)) $fatal(1, "missing +dir");
        file = $fopen($sformatf("%0s/iq_cases.hex", directory), "r");
        if (file == 0) $fatal(1, "no cases");
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        if (active !== 1'b0) $fatal(1, "the correction is on after reset");

        count = $fscanf(file, "%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d", v[0], v[1], v[2], v[3], v[4], v[5],
                        v[6], v[7], v[8], v[9], v[10], v[11], v[12], v[13], v[14], v[15], v[16]);
        while (count == 17) begin
            load = v[0];
            enable_in = v[1];
            gain_i_in = v[2];
            gain_q_in = v[3];
            cross_in = v[4];
            dc_i_in = v[5];
            dc_q_in = v[6];
            mute = v[7];
            in_valid = v[8];
            in_i = v[9];
            in_q = v[10];
            @(negedge clk);
            if (out_valid !== v[11][0] || $signed(out_i) != v[12] || $signed(out_q) != v[13] || active !== v[14][0]
                || refused != v[15] || clip_count != v[16])
                $fatal(1, "case %0d: %b %0d %0d %b %0d %0d", cases, out_valid, out_i, out_q, active, refused, clip_count);
            cases = cases + 1;
            count = $fscanf(file, "%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d", v[0], v[1], v[2], v[3], v[4], v[5],
                            v[6], v[7], v[8], v[9], v[10], v[11], v[12], v[13], v[14], v[15], v[16]);
        end
        if (cases != 4000) $fatal(1, "%0d cases", cases);
        $display("%0d clocks equal to the model, %0d sets refused, %0d samples saturated", cases, refused, clip_count);
        $display("PASS synwave_iq_correct_tb");
        $finish;
    end
endmodule
