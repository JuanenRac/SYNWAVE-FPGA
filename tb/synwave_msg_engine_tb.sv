// =============================================================================
// SYNWAVE - tb/synwave_msg_engine_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The message engine alone: its ENGINE_ARM_REPLY is, byte for byte, the shared case V-21 of SYNWAVE-CORE (arming refused
// for a missing external reference), and a reply that finds no room is dropped when the next frame comes. Simulation only.
module synwave_msg_engine_tb;
    import synwave_frame_pkg::*;

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic        engine_enable = 1'b1, msg_valid = 1'b0, acting;
    logic [15:0] msg_refusal = RESULT_OK, msg_type = 16'd0;
    logic [31:0] msg_sequence = 32'd0, msg_transaction = 32'd0, msg_generation = 32'd3;
    logic [63:0] msg_boot = 64'h1122_3344_5566_7788, boot_id = 64'h1122_3344_5566_7788;
    logic [127:0] msg_words = '0;
    logic [31:0] generation = 32'd3, inhibit_reason = 32'h0000_0101, uptime_s = 32'd0;
    logic        armed_state = 1'b0, tx_enable = 1'b0, over_ceiling = 1'b0, muted = 1'b1;
    logic [12:0] fault_latched = 13'd0;
    logic        arm_order, tx_order, ceiling_go, level_go, clear_go;
    logic [31:0] ceiling_value, level_gain, clear_bits, clear_event, replies_dropped;
    logic [15:0] level_ramp_ms;
    logic [7:0]  level_channel;
    logic        ceiling_answer = 1'b0, level_answer = 1'b0, clear_answer = 1'b0, clear_muted = 1'b1;
    logic [1:0]  ceiling_result = 2'd0, level_result = 2'd0, clear_result = 2'd0;
    logic [31:0] ceiling_stored = 32'd0, committed_sum = 32'd0;
    logic [127:0] committed_gain = '0;
    logic [3:0]  committed_active = 4'd0;
    logic [12:0] clear_left = 13'd0;
    logic        full = 1'b0, others_want = 1'b0, owning, w_en, sequence_taken;
    logic [10:0] w_addr;
    logic [31:0] w_data, sequence_next = 32'd12;

    synwave_msg_engine dut (.*);

    logic [31:0] written [0:31];
    logic [31:0] length = 32'd0;
    integer      rings = 0, failures = 0;
    always @(posedge clk) begin
        if (w_en) begin
            if (w_addr == 11'h500) length <= w_data;
            else if (w_addr == 11'h501) rings <= rings + 1;
            else written[w_addr[4:0]] <= w_data;
        end
    end

    task automatic check(input logic ok, input string what);
        if (ok !== 1'b1) begin
            failures = failures + 1;
            $display("FAIL %s", what);
        end
    endtask

    task automatic frame(input logic [15:0] kind, input integer number, input integer txn, input logic [127:0] words);
        @(negedge clk);
        msg_type = kind;
        msg_sequence = number;
        msg_transaction = txn;
        msg_words = words;
        msg_valid = 1'b1;
        @(negedge clk) msg_valid = 1'b0;
        repeat (60) @(negedge clk);
    endtask

    logic [31:0] wanted [0:17];

    initial begin
        #100_000 $fatal(1, "synwave_msg_engine_tb timed out");
    end

    initial begin
        wanted[0] = 32'h56415753;
        wanted[1] = 32'h00000001;
        wanted[2] = 32'h00010031;
        wanted[3] = 32'h0000001C;
        wanted[4] = 32'h0000000D;
        wanted[5] = 32'h00000009;
        wanted[6] = 32'h55667788;
        wanted[7] = 32'h11223344;
        wanted[8] = 32'h00000003;
        wanted[9] = 32'h9EF43F50;
        wanted[10] = 32'h00000018;
        wanted[11] = 32'h0000000A;
        wanted[12] = 32'hFFFFFFFF;
        wanted[13] = 32'h00000003;
        wanted[14] = 32'h00000000;
        wanted[15] = 32'h00000000;
        wanted[16] = 32'h00000100;
        wanted[17] = 32'hC68F2BFA;
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        frame(MSG_HELLO, 9, 0, {64'h5E55, 64'd0});
        check(rings == 1 && written[2] == {FLAG_RESPONSE, MSG_HELLO_ACK} && length == 32'd92, "HELLO_ACK");
        sequence_next = 32'd13;
        frame(MSG_ENGINE_ARM_REQUEST, 10, 9, 128'd60000);
        check(rings == 2 && length == 32'd72, "length of the reply");
        for (int i = 0; i < 18; i = i + 1) begin
            if (written[i] !== wanted[i]) $display("word %0d is %h, V-21 has %h", i, written[i], wanted[i]);
            check(written[i] === wanted[i], "V-21");
        end
        check(!arm_order && !tx_order, "a refused arm asks for nothing");

        full = 1'b1;
        frame(MSG_GET_STATUS, 11, 0, 128'd0);
        check(rings == 2 && replies_dropped == 0, "a reply waits for room");
        frame(MSG_GET_STATUS, 12, 0, 128'd0);
        check(replies_dropped == 1, "and is dropped when the next frame comes");
        full = 1'b0;
        repeat (60) @(negedge clk);
        check(rings == 3 && written[11] == 32'd12, "the last one is answered");

        if (failures == 0) $display("PASS synwave_msg_engine_tb");
        else $fatal(1, "synwave_msg_engine_tb: %0d failures", failures);
        $finish;
    end
endmodule
