// =============================================================================
// SYNWAVE - tb/synwave_dab_tx_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The whole chain: five transmission frames of a made-up ensemble, from the bytes to I/Q. Every bit pair given to the
// modulator and every output sample is compared with the integer model, without tolerance. Commands that must be rejected
// are mixed in the first CIF.
module synwave_dab_tx_tb;
    localparam integer FRAMES = 5;
    localparam integer PAIRS = FRAMES * 75 * 1536;
    localparam integer SAMPLES = FRAMES * 196608;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic cmd_valid = 1'b0;
    logic in_valid = 1'b0;
    logic cmd_ready, in_ready, out_valid, clipped;
    logic [1:0]  cmd_op = 2'd0, cmd_kind = 2'd0;
    logic [2:0]  cmd_level = 3'd0;
    logic [7:0]  cmd_n = 8'd0, in_byte = 8'd0;
    logic [9:0]  cmd_sad = 10'd0;
    logic [15:0] rejected;
    logic signed [15:0] out_i, out_q;

    synwave_dab_tx dut (
        .clk(clk), .rst_n(rst_n), .clear(1'b0), .tx_enable(1'b1), .cmd_valid(cmd_valid), .cmd_ready(cmd_ready),
        .cmd_op(cmd_op), .cmd_kind(cmd_kind), .cmd_level(cmd_level), .cmd_n(cmd_n), .cmd_sad(cmd_sad), .rejected(rejected),
        .in_valid(in_valid), .in_ready(in_ready), .in_byte(in_byte), .out_valid(out_valid), .out_ready(1'b1), .out_i(out_i),
        .out_q(out_q), .clipped(clipped)
    );

    always #5 clk = ~clk;

    initial begin
        #1_000_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    logic [39:0] commands [0:255];
    logic [7:0]  bytes [0:65535];
    logic [1:0]  pairs [0:PAIRS-1];
    logic [31:0] samples [0:SAMPLES-1];
    integer count, c, at_byte = 0, fed, length, waited, must_reject = 0, got_pairs = 0, got_samples = 0;
    reg [2047:0] directory;

    always @(posedge clk) begin
        if (dut.din_valid && dut.din_ready) begin
            if (got_pairs >= PAIRS) $fatal(1, "more bit pairs than expected");
            if (dut.din !== pairs[got_pairs]) $fatal(1, "bit pair %0d is %b, the model says %b", got_pairs, dut.din, pairs[got_pairs]);
            got_pairs <= got_pairs + 1;
        end
        if (out_valid) begin
            if (got_samples >= SAMPLES) $fatal(1, "more samples than expected");
            if ({out_i, out_q} !== samples[got_samples])
                $fatal(1, "sample %0d: %0d %0d, the model says %0d %0d", got_samples, out_i, out_q,
                       $signed(samples[got_samples][31:16]), $signed(samples[got_samples][15:0]));
            got_samples <= got_samples + 1;
        end
    end

    initial begin
        if (!$value$plusargs("dir=%s", directory)) $fatal(1, "missing +dir");
        if (!$value$plusargs("cmds=%d", count)) $fatal(1, "missing +cmds");
        $readmemh($sformatf("%0s/tx_cmd.hex", directory), commands);
        $readmemh($sformatf("%0s/tx_bytes.hex", directory), bytes);
        $readmemh($sformatf("%0s/tx_pairs.hex", directory), pairs);
        $readmemh($sformatf("%0s/tx_iq.hex", directory), samples);
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        for (c = 0; c < count; c = c + 1) begin
            waited = 0;
            while (!cmd_ready) begin
                @(negedge clk);
                waited = waited + 1;
                if (waited > 5_000_000) $fatal(1, "command %0d is never accepted", c);
            end
            {cmd_op, cmd_kind, cmd_level, cmd_n, cmd_sad} = commands[c][24:0];
            length = commands[c][37:25];
            must_reject = must_reject + commands[c][38];
            cmd_valid = 1'b1;
            @(negedge clk);
            cmd_valid = 1'b0;
            if (rejected !== must_reject[15:0]) $fatal(1, "command %0d: %0d rejected, expected %0d", c, rejected, must_reject);
            fed = 0;
            waited = 0;
            while (fed < length) begin
                in_valid = waited % 13 != 6;
                in_byte = bytes[at_byte + fed];
                #1;
                if (in_valid && in_ready) begin
                    fed = fed + 1;
                    waited = 0;
                end
                waited = waited + 1;
                if (waited > 2000) $fatal(1, "command %0d stalled after %0d bytes", c, fed);
                @(negedge clk);
            end
            in_valid = 1'b0;
            at_byte = at_byte + length;
        end

        waited = 0;
        while (got_samples < SAMPLES) begin
            @(negedge clk);
            waited = waited + 1;
            if (waited > 30_000_000) $fatal(1, "stalled after %0d samples", got_samples);
        end
        repeat (200) @(negedge clk);
        if (got_pairs != PAIRS || out_valid !== 1'b0) $fatal(1, "%0d pairs taken", got_pairs);
        if (must_reject != 10) $fatal(1, "%0d commands to reject in the vectors", must_reject);
        if (clipped !== 1'b0) $fatal(1, "the output was clipped");
        $display("%0d transmission frames: %0d bit pairs and %0d samples equal to the model, %0d commands rejected",
                 FRAMES, got_pairs, got_samples, rejected);
        $display("PASS synwave_dab_tx_tb");
        $finish;
    end
endmodule
