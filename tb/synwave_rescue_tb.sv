// =============================================================================
// SYNWAVE - tb/synwave_rescue_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The rescue image: a good work image, then every way of failing, with a configuration port that stalls, and the frames
// of configuration and arming, all refused. The images are invented words; nothing is a bitstream. RF stays inhibited
// throughout.
module synwave_rescue_tb;
    import synwave_frame_pkg::*;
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

    logic [63:0] boot_id = 64'h1122_3344_5566_7788;
    logic        in_w_en = 1'b0, out_r_free = 1'b0, in_full, out_full;
    logic [10:0] in_w_addr = 11'd0, out_r_addr = 11'd0;
    logic [31:0] in_w_data = 32'd0, out_r_data;

    synwave_rescue_top #(.FPGA_BUILD_ID(32'h5E5C_0001), .MAX_BYTES(WORDS * 4), .TIMEOUT_CYCLES(LIMIT)) dut (
        .clk(clk), .rst_n(rst_n), .boot_id(boot_id), .in_w_en(in_w_en), .in_w_addr(in_w_addr),
        .in_w_data(in_w_data), .in_full(in_full), .out_r_addr(out_r_addr), .out_r_data(out_r_data),
        .out_r_free(out_r_free), .out_full(out_full),
        .s_axi_awaddr(12'd0), .s_axi_awvalid(1'b0), .s_axi_awready(), .s_axi_wdata(32'd0),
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

    // ------------------------------------------------------------------------------------------------ frames
    logic [31:0] frame [0:19];
    logic [31:0] host_sequence = 32'd0, got_type, got_result, got_state;

    function automatic logic [31:0] frame_crc(input logic [31:0] crc, input logic [31:0] data);
        logic [31:0] next;
        next = crc;
        for (int b = 0; b < 4; b = b + 1) begin
            next = next ^ {24'd0, data[b*8 +: 8]};
            for (int i = 0; i < 8; i = i + 1)
                next = (next >> 1) ^ (CRC32C_POLYNOMIAL & {32{next[0]}});
        end
        return next;
    endfunction

    task automatic mail(input logic [10:0] address, input logic [31:0] data);
        @(negedge clk);
        in_w_en = 1'b1;
        in_w_addr = address;
        in_w_data = data;
        @(negedge clk);
        in_w_en = 1'b0;
    endtask

    task automatic peek(input logic [10:0] address, output logic [31:0] value);
        @(negedge clk) out_r_addr = address;
        @(negedge clk) value = out_r_data;
    endtask

    // A frame with `payload` words, the first and the third given, then its reply read and freed.
    task automatic ask(input logic [15:0] kind, input integer payload, input logic [31:0] p0, input logic [31:0] p2,
                       input logic [15:0] replied, input logic [15:0] result, input string what);
        logic [31:0] crc;
        integer words, waited;
        host_sequence = host_sequence + 32'd1;
        frame[0] = MAGIC;
        frame[1] = 32'h0000_0001;
        frame[2] = {16'd0, kind};
        frame[3] = payload * 4;
        frame[4] = host_sequence;
        frame[5] = host_sequence;
        frame[6] = boot_id[31:0];
        frame[7] = boot_id[63:32];
        frame[8] = 32'd0;
        crc = 32'hFFFF_FFFF;
        for (int i = 0; i < 9; i = i + 1) crc = frame_crc(crc, frame[i]);
        frame[9] = ~frame_crc(crc, 32'd0);
        for (int i = 0; i < payload; i = i + 1) frame[10 + i] = i == 0 ? p0 : i == 2 ? p2 : 32'd0;
        words = 10 + payload;
        crc = 32'hFFFF_FFFF;
        for (int i = 0; i < words; i = i + 1) crc = frame_crc(crc, frame[i]);
        frame[words] = ~crc;
        for (int i = 0; i <= words; i = i + 1) mail(11'(i), frame[i]);
        mail(11'h500, (words + 1) * 4);
        mail(11'h501, 32'd1);
        waited = 0;
        while (out_full !== 1'b1 && waited < 5000) begin
            @(negedge clk);
            waited = waited + 1;
        end
        check(out_full, what);
        peek(11'd2, got_type);
        peek(11'd10, got_result);
        peek(11'd15, got_state);
        check(got_type == {FLAG_RESPONSE, replied} && got_result[15:0] == result, what);
        @(negedge clk) out_r_free = 1'b1;
        @(negedge clk) out_r_free = 1'b0;
        repeat (20) @(negedge clk);
        check(tx_enable === 1'b0 && rf_request === 1'b0, "no frame puts anything on air");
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

        ask(MSG_ENGINE_ARM_REQUEST, 2, 32'd60000, 32'd0, MSG_NACK, RESULT_NOT_READY, "arm before a session");
        ask(MSG_HELLO, 6, 32'd0, 32'h5E55_0001, MSG_HELLO_ACK, RESULT_OK, "a session opens");
        ask(MSG_GET_STATUS, 0, 32'd0, 32'd0, MSG_STATUS_REPLY, RESULT_OK, "the state is read");
        check(got_state == 32'd1, "DISCOVERY, never more");
        ask(MSG_CONFIG_COMMIT, 8, 32'd1, 32'd0, MSG_NACK, RESULT_NOT_READY, "no configuration");
        ask(MSG_CONFIG_ABORT, 0, 32'd0, 32'd0, MSG_NACK, RESULT_NOT_READY, "no configuration to abort");
        ask(MSG_LEVEL_CEILING_SET_REQUEST, 2, 32'h8000_0000, 32'd0, MSG_NACK, RESULT_NOT_READY, "no ceiling");
        ask(MSG_ENGINE_ARM_REQUEST, 2, 32'd60000, 32'd0, MSG_NACK, RESULT_NOT_READY, "no arm");
        ask(MSG_TX_ACTIVATE_REQUEST, 1, 32'd1, 32'd0, MSG_NACK, RESULT_NOT_READY, "no activate");
        ask(MSG_LEVEL_SET_REQUEST, 4, 32'd0, 32'd0, MSG_NACK, RESULT_NOT_READY, "no level");
        ask(MSG_FAULT_CLEAR_REQUEST, 2, 32'd0, 32'd0, MSG_NACK, RESULT_NOT_READY, "no fault clear");
        ask(MSG_ENGINE_DISARM, 1, 32'd0, 32'd0, MSG_ENGINE_DISARM_ACK, RESULT_OK, "DISARM is acknowledged");

        check(tx_enable === 1'b0 && rf_request === 1'b0 && out_i === 16'sd0 && out_q === 16'sd0, "RF inhibited");
        if (failures == 0) $display("PASS synwave_rescue_tb");
        else $fatal(1, "synwave_rescue_tb: %0d failures", failures);
        $finish;
    end
endmodule
