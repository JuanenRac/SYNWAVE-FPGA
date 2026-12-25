// =============================================================================
// SYNWAVE - tb/synwave_rescue_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The rescue image: a good work image, then every way of failing, with a configuration port that stalls. The images are
// invented words; nothing is a bitstream. RF stays inhibited throughout.
module synwave_rescue_tb;
    localparam int LIMIT = 200, WORDS = 64;

    logic clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    logic        load_wr_en = 1'b0;
    logic [7:0]  load_wr_addr = 8'd0, load_rd_addr = 8'h04;
    logic [31:0] load_wr_data = 32'd0, load_rd_data, cfg_data, s_axi_rdata;
    logic        cfg_start, cfg_abort, cfg_valid, cfg_ready, image_ok, tx_enable, rf_request;
    logic signed [15:0] out_i, out_q;
    logic        s_axi_arvalid = 1'b0, s_axi_rvalid;
    logic [11:0] s_axi_araddr = 12'd0;

    synwave_rescue_top #(.FPGA_BUILD_ID(32'h5E5C_0001), .MAX_BYTES(WORDS * 4), .TIMEOUT_CYCLES(LIMIT)) dut (
        .clk(clk), .rst_n(rst_n), .s_axi_awaddr(12'd0), .s_axi_awvalid(1'b0), .s_axi_awready(), .s_axi_wdata(32'd0),
        .s_axi_wstrb(4'd0), .s_axi_wvalid(1'b0), .s_axi_wready(), .s_axi_bresp(), .s_axi_bvalid(), .s_axi_bready(1'b1),
        .s_axi_araddr(s_axi_araddr), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(), .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(1'b1), .load_wr_en(load_wr_en),
        .load_wr_addr(load_wr_addr), .load_wr_data(load_wr_data), .load_rd_addr(load_rd_addr),
        .load_rd_data(load_rd_data), .cfg_start(cfg_start), .cfg_abort(cfg_abort), .cfg_valid(cfg_valid),
        .cfg_data(cfg_data), .cfg_ready(cfg_ready), .image_ok(image_ok), .tx_enable(tx_enable),
        .rf_request(rf_request), .out_i(out_i), .out_q(out_q)
    );

    // The port takes a word one cycle in three, or never when it is stuck.
    logic stuck = 1'b0;
    integer phase = 0, taken = 0, aborts = 0, failures = 0;
    logic [31:0] sink [0:WORDS-1];
    assign cfg_ready = !stuck && phase == 0;
    always @(posedge clk) begin
        phase <= phase == 2 ? 0 : phase + 1;
        if (cfg_start) taken = 0;
        if (cfg_abort) aborts = aborts + 1;
        if (cfg_valid && cfg_ready) begin
            if (taken < WORDS) sink[taken] = cfg_data;
            taken = taken + 1;
        end
    end

    function automatic logic [31:0] image_word(input integer i);
        image_word = 32'hC0DE_0000 ^ (i * 32'h0103_0507);
    endfunction

    function automatic logic [31:0] crc_of(input integer words);
        logic [31:0] crc, data;
        crc = 32'hFFFF_FFFF;
        for (int w = 0; w < words; w = w + 1) begin
            data = image_word(w);
            for (int b = 0; b < 4; b = b + 1) begin
                crc = crc ^ {24'd0, data[b*8 +: 8]};
                for (int i = 0; i < 8; i = i + 1) crc = (crc >> 1) ^ (32'h82F6_3B78 & {32{crc[0]}});
            end
        end
        return ~crc;
    endfunction

    task automatic check(input logic ok, input string what);
        if (ok !== 1'b1) begin
            failures = failures + 1;
            $display("FAIL %s at %0t (status %h)", what, $time, load_rd_data);
        end
    endtask

    task automatic put(input logic [7:0] address, input logic [31:0] data);
        @(negedge clk);
        load_wr_en = 1'b1;
        load_wr_addr = address;
        load_wr_data = data;
        @(negedge clk);
        load_wr_en = 1'b0;
    endtask

    task automatic get(input logic [7:0] address);
        @(negedge clk) load_rd_addr = address;
        @(negedge clk);
        @(negedge clk);
    endtask

    task automatic begin_image(input integer bytes, input logic [31:0] crc);
        put(8'h08, bytes);
        put(8'h0C, crc);
        put(8'h00, 32'd1);
    endtask

    // Words are sent only while the queue has room, as the host does.
    task automatic send(input integer first, input integer words);
        for (int w = first; w < first + words; w = w + 1) begin
            get(8'h14);
            while (load_rd_data == 0) get(8'h14);
            put(8'h18, image_word(w));
        end
    endtask

    task automatic status(input logic [7:0] state, input logic [7:0] cause, input string what);
        repeat (300) @(negedge clk);
        get(8'h04);
        check(load_rd_data === {16'd0, cause, state}, what);
    endtask

    initial begin
        #1000000 $fatal(1, "synwave_rescue_tb timed out");
    end

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        status(8'd0, 8'd0, "free after reset");
        @(negedge clk) s_axi_araddr = 12'h908;
        s_axi_arvalid = 1'b1;
        @(negedge clk) s_axi_arvalid = 1'b0;
        check(s_axi_rvalid && s_axi_rdata === 32'h5E5C_0001, "the rescue image says what it is");

        put(8'h18, 32'h1234_5678);
        status(8'd0, 8'd0, "a word without a start is ignored");

        begin_image(WORDS * 4, crc_of(WORDS));
        send(0, WORDS);
        status(8'd3, 8'd0, "a good image");
        check(image_ok && taken == WORDS, "every word reached the port");
        for (int w = 0; w < WORDS; w = w + 1) check(sink[w] === image_word(w), "words in order");
        get(8'h10);
        check(load_rd_data == WORDS * 4, "bytes received");

        aborts = 0;
        begin_image(32, crc_of(8) ^ 32'd1);
        send(0, 8);
        status(8'd4, 8'd2, "altered image: the CRC does not match");
        check(!image_ok && aborts == 1, "and it is not to be used");

        begin_image(0, 32'd0);
        status(8'd4, 8'd1, "no length");
        begin_image(30, 32'd0);
        status(8'd4, 8'd1, "a length that is not words");
        begin_image(WORDS * 4 + 4, 32'd0);
        status(8'd4, 8'd1, "larger than the part");

        begin_image(32, crc_of(8));
        send(0, 3);
        status(8'd4, 8'd4, "cut in the middle: time limit");

        begin_image(32, crc_of(8));
        send(0, 3);
        put(8'h00, 32'd2);
        status(8'd4, 8'd3, "aborted");

        stuck = 1'b1;
        begin_image(128, crc_of(32));
        for (int w = 0; w < 17; w = w + 1) put(8'h18, image_word(w));
        status(8'd4, 8'd5, "a word too many for a full queue is not lost in silence");
        begin_image(32, crc_of(8));
        send(0, 8);
        repeat (LIMIT) @(negedge clk);
        status(8'd4, 8'd4, "a port that never takes: time limit");
        stuck = 1'b0;

        begin_image(32, crc_of(8));
        send(0, 8);
        status(8'd3, 8'd0, "a good image after the failures");
        check(image_ok, "usable again");
        rst_n = 1'b0;
        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        status(8'd0, 8'd0, "a reset forgets it");
        check(!image_ok, "not ok after reset");

        check(tx_enable === 1'b0 && rf_request === 1'b0 && out_i === 16'sd0 && out_q === 16'sd0, "RF inhibited");
        if (failures == 0) $display("PASS synwave_rescue_tb");
        else $fatal(1, "synwave_rescue_tb: %0d failures", failures);
        $finish;
    end
endmodule
