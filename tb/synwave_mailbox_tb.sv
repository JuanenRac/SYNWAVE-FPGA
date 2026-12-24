// =============================================================================
// SYNWAVE - tb/synwave_mailbox_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

module synwave_mailbox_tb;
    logic        clk = 1'b0, rst_n = 1'b0, w_en = 1'b0, r_free = 1'b0, full;
    logic [9:0]  w_addr = 10'd0, r_addr = 10'd0;
    logic [31:0] w_data = 32'd0, r_data;
    logic [3:0]  w_strb = 4'd0;
    integer      i;

    synwave_mailbox #(.WORDS(256), .MIN_BYTES(8), .MAX_BYTES(1024)) dut (
        .clk(clk), .rst_n(rst_n), .w_en(w_en), .w_addr(w_addr), .w_data(w_data), .w_strb(w_strb), .r_addr(r_addr),
        .r_data(r_data), .r_free(r_free), .full(full)
    );

    always #8 clk = ~clk;

    task automatic write(input logic [9:0] address, input logic [31:0] data, input logic [3:0] strobe);
        @(negedge clk);
        w_addr = address;
        w_data = data;
        w_strb = strobe;
        w_en = 1'b1;
        @(negedge clk);
        w_en = 1'b0;
    endtask

    task automatic expect_word(input logic [9:0] address, input logic [31:0] expected);
        @(negedge clk);
        r_addr = address;
        @(negedge clk);
        if (r_data !== expected) $fatal(1, "word %h reads %h, expected %h", address, r_data, expected);
    endtask

    task automatic free_box;
        @(negedge clk);
        r_free = 1'b1;
        @(negedge clk);
        r_free = 1'b0;
    endtask

    // A bench that waits for something that never comes fails instead of hanging.
    initial begin
        #2_000_000 $fatal(1, "synwave_mailbox_tb did not finish");
    end

    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        expect_word(10'h301, 32'd0);
        expect_word(10'h302, 32'd0);

        // Lengths out of range do not ring, and are counted. So is a length of zero after reset.
        write(10'h301, 32'd1, 4'hF);
        write(10'h300, 32'd7, 4'hF);
        write(10'h301, 32'd1, 4'hF);
        write(10'h300, 32'd1025, 4'hF);
        write(10'h301, 32'd1, 4'hF);
        expect_word(10'h301, 32'd0);
        expect_word(10'h303, 32'd3);

        for (i = 0; i < 256; i = i + 1) write(i[9:0], 32'h1000_0000 + i, 4'hF);
        write(10'd5, 32'hFFFF_FFFF, 4'b0010);
        write(10'h300, 32'd1024, 4'hF);
        write(10'h301, 32'd0, 4'hF);    // writing 0 does not ring
        expect_word(10'h301, 32'd0);
        write(10'h301, 32'd1, 4'hF);
        expect_word(10'h301, 32'd1);
        expect_word(10'h302, 32'd1);
        if (!full) $fatal(1, "full after ringing");

        // While full the writer changes nothing and each ring is counted.
        write(10'd0, 32'hDEAD_BEEF, 4'hF);
        write(10'h300, 32'd16, 4'hF);
        write(10'h301, 32'd1, 4'hF);
        expect_word(10'd0, 32'h1000_0000);
        expect_word(10'd5, 32'h1000_FF05);
        expect_word(10'd255, 32'h1000_00FF);
        expect_word(10'h300, 32'd1024);
        expect_word(10'h302, 32'd1);
        expect_word(10'h303, 32'd4);

        free_box;
        expect_word(10'h301, 32'd0);
        write(10'd0, 32'h1234_5678, 4'hF);
        write(10'h300, 32'd8, 4'hF);
        write(10'h301, 32'd1, 4'hF);
        expect_word(10'd0, 32'h1234_5678);
        expect_word(10'h302, 32'd2);

        // A bus reset empties it.
        @(negedge clk);
        rst_n = 1'b0;
        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        expect_word(10'h301, 32'd0);
        expect_word(10'h300, 32'd0);
        expect_word(10'h302, 32'd0);
        expect_word(10'h3FF, 32'd0);

        $display("PASS synwave_mailbox_tb");
        $finish;
    end
endmodule
