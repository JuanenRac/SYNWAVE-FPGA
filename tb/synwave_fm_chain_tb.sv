// =============================================================================
// SYNWAVE - tb/synwave_fm_chain_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Runs one scenario written by tb/run_dsp_sim.py and compares the multiplex and the I/Q, bit for bit, with the host model.
module synwave_fm_chain_tb;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic tx_enable;
    logic in_valid = 1'b0;
    logic signed [15:0] left = 16'sd0, right = 16'sd0;
    logic [17:0] preemph_k;
    logic [31:0] pilot_inc, deviation_word;
    logic [14:0] audio_level, pilot_level, rds_level;
    logic limit_en, stereo_en, rds_en, rds_bit_take;
    logic signed [31:0] carrier_word;
    logic mpx_valid, clipped, iq_valid;
    logic signed [15:0] mpx, i, q;

    logic [31:0] stimulus [0:65535];
    logic [47:0] expected [0:65535];  // {mpx, i, q}
    logic        bits [0:255];
    integer total, gap, mute_from, mute_to, expect_clipped, out_file, n;
    integer taken = 0, mpx_count = 0, iq_count = 0;
    reg [2047:0] path;

    wire rds_bit = bits[taken % 256];
    assign tx_enable = !(iq_count >= mute_from && iq_count < mute_to);

    synwave_fm_chain dut (
        .clk(clk), .rst_n(rst_n), .tx_enable(tx_enable), .in_valid(in_valid), .left(left), .right(right), .preemph_k(preemph_k),
        .pilot_inc(pilot_inc), .audio_level(audio_level), .pilot_level(pilot_level), .rds_level(rds_level), .limit_en(limit_en),
        .stereo_en(stereo_en), .rds_en(rds_en), .rds_bit_take(rds_bit_take), .rds_bit(rds_bit), .carrier_word(carrier_word),
        .deviation_word(deviation_word), .mpx_valid(mpx_valid), .mpx(mpx), .clipped(clipped), .iq_valid(iq_valid), .i(i), .q(q)
    );

    always #5 clk = ~clk;

    always @(posedge clk) if (rds_bit_take) taken <= taken + 1;

    always @(negedge clk) begin
        if (mpx_valid) begin
            if (mpx_count >= total) $fatal(1, "more multiplex samples than audio samples");
            if (mpx !== $signed(expected[mpx_count][47:32]))
                $fatal(1, "sample %0d: mpx %0d, the model says %0d", mpx_count, mpx, $signed(expected[mpx_count][47:32]));
            mpx_count = mpx_count + 1;
        end
        if (iq_valid) begin
            if (iq_count >= total) $fatal(1, "more I/Q samples than audio samples");
            if (!tx_enable) begin
                if (i !== 16'sd0 || q !== 16'sd0) $fatal(1, "sample %0d: I/Q %0d %0d while muted", iq_count, i, q);
            end else if (i !== $signed(expected[iq_count][31:16]) || q !== $signed(expected[iq_count][15:0]))
                $fatal(1, "sample %0d: I/Q %0d %0d, the model says %0d %0d", iq_count, i, q,
                       $signed(expected[iq_count][31:16]), $signed(expected[iq_count][15:0]));
            $fdisplay(out_file, "%0d %0d %0d", $signed(expected[iq_count][47:32]), i, q);
            iq_count = iq_count + 1;
        end
    end

    function integer number(input [255:0] name);
        integer value;
        reg [255:0] format;
        begin
            $sformat(format, "%0s=%%d", name);
            if (!$value$plusargs(format, value)) $fatal(1, "missing +%0s", name);
            number = value;
        end
    endfunction

    initial begin
        total = number("n");
        gap = number("gap");
        preemph_k = number("k");
        pilot_inc = number("pinc");
        deviation_word = number("dev");
        audio_level = number("audio");
        pilot_level = number("pilot");
        rds_level = number("rds");
        limit_en = number("limit");
        stereo_en = number("stereo");
        rds_en = number("rdson");
        carrier_word = number("carrier");
        mute_from = number("mutefrom");
        mute_to = number("muteto");
        expect_clipped = number("clip");
        if (!$value$plusargs("stim=%s", path)) $fatal(1, "missing +stim");
        $readmemh(path, stimulus, 0, total - 1);
        if (!$value$plusargs("exp=%s", path)) $fatal(1, "missing +exp");
        $readmemh(path, expected, 0, total - 1);
        if (!$value$plusargs("bits=%s", path)) $fatal(1, "missing +bits");
        $readmemb(path, bits);
        if (!$value$plusargs("out=%s", path)) $fatal(1, "missing +out");
        out_file = $fopen(path, "w");

        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);
        for (n = 0; n < total; n = n + 1) begin
            in_valid = 1'b1;
            {left, right} = stimulus[n];
            @(negedge clk);
            if (gap > 1) begin
                in_valid = 1'b0;
                repeat (gap - 1) @(negedge clk);
            end
        end
        in_valid = 1'b0;
        repeat (20) @(negedge clk);
        if (mpx_count != total || iq_count != total) $fatal(1, "got %0d and %0d samples of %0d", mpx_count, iq_count, total);
        if (clipped !== expect_clipped[0]) $fatal(1, "clipped is %b", clipped);
        $fclose(out_file);
        $display("PASS synwave_fm_chain_tb %0d samples", total);
        $finish;
    end
endmodule
