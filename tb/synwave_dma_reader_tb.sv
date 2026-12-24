// =============================================================================
// SYNWAVE - tb/synwave_dma_reader_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Against a memory model with random delays from a fixed seed and injected failures. Every figure is invented.
module synwave_dma_reader_tb;
    localparam int LIMIT = 600;

    logic        clk = 1'b0, rst_n = 1'b0, flush = 1'b0;
    logic        cmd_valid = 1'b0, cmd_ready;
    logic [63:0] cmd_addr = 64'd0;
    logic [15:0] cmd_bytes = 16'd0;
    logic        req_valid, req_ready = 1'b0;
    logic [63:0] req_addr;
    logic [15:0] req_bytes;
    logic [7:0]  req_tag;
    logic        rsp_valid = 1'b0, rsp_last = 1'b0, rsp_error = 1'b0;
    logic [7:0]  rsp_tag = 8'd0;
    logic [31:0] rsp_data = 32'd0;
    logic        wr_valid, done, fault;
    logic [13:0] wr_index;
    logic [31:0] wr_data, error_count;
    logic [2:0]  cause;

    logic        zero_cmd = 1'b0, zero_req, zero_done, zero_fault;
    logic [2:0]  zero_cause;

    logic [63:0] base = 64'd0;
    integer      written = 0, dones = 0, requests = 0;
    integer      seed = 7;
    logic [31:0] errors_before;

    synwave_dma_reader #(.TIMEOUT_CYCLES(LIMIT), .MAX_REQUEST(128), .MAX_BYTES(1024)) dut (
        .clk(clk), .rst_n(rst_n), .flush(flush), .cmd_valid(cmd_valid), .cmd_ready(cmd_ready), .cmd_addr(cmd_addr),
        .cmd_bytes(cmd_bytes), .req_valid(req_valid), .req_ready(req_ready), .req_addr(req_addr),
        .req_bytes(req_bytes), .req_tag(req_tag), .rsp_valid(rsp_valid), .rsp_tag(rsp_tag), .rsp_data(rsp_data),
        .rsp_last(rsp_last), .rsp_error(rsp_error), .wr_valid(wr_valid), .wr_index(wr_index), .wr_data(wr_data),
        .done(done), .fault(fault), .cause(cause), .error_count(error_count)
    );

    // The time limit left at zero: every read faults.
    synwave_dma_reader zero (
        .clk(clk), .rst_n(rst_n), .flush(1'b0), .cmd_valid(zero_cmd), .cmd_ready(), .cmd_addr(64'h1000),
        .cmd_bytes(16'd64), .req_valid(zero_req), .req_ready(1'b1), .req_addr(), .req_bytes(), .req_tag(),
        .rsp_valid(1'b0), .rsp_tag(8'd0), .rsp_data(32'd0), .rsp_last(1'b0), .rsp_error(1'b0), .wr_valid(),
        .wr_index(), .wr_data(), .done(zero_done), .fault(zero_fault), .cause(zero_cause), .error_count()
    );

    always #8 clk = ~clk;

    function automatic [31:0] pattern(input logic [63:0] address);
        pattern = address[31:0] ^ 32'hA5A5_0000;
    endfunction

    always @(posedge clk) begin
        if (wr_valid) begin
            if (wr_index != written || wr_data !== pattern(base + 4 * written))
                $fatal(1, "word %0d: index %0d data %h", written, wr_index, wr_data);
            written = written + 1;
        end
        if (done) dones = dones + 1;
        if (req_valid && req_ready) begin
            requests = requests + 1;
            if (req_bytes == 0 || req_bytes > 128 || req_addr[11:0] + req_bytes > 4096)
                $fatal(1, "bad request %h %0d", req_addr, req_bytes);
        end
    end

    task automatic cycles(input integer n);
        repeat (n) @(negedge clk);
    endtask

    task automatic check(input logic condition, input string what);
        if (condition !== 1'b1) $fatal(1, "%s", what);
    endtask

    task automatic command(input logic [63:0] address, input logic [15:0] bytes);
        cycles(1);
        check(cmd_ready, "ready for a command");
        base = address;
        written = 0;
        dones = 0;
        cmd_addr = address;
        cmd_bytes = bytes;
        cmd_valid = 1'b1;
        cycles(1);
        cmd_valid = 1'b0;
    endtask

    task automatic take(output logic [63:0] address, output integer words, output logic [7:0] tag);
        cycles($urandom(seed) % 4);
        while (req_valid !== 1'b1) cycles(1);
        address = req_addr;
        words = req_bytes / 4;
        tag = req_tag;
        req_ready = 1'b1;
        cycles(1);
        req_ready = 1'b0;
    endtask

    task automatic send(input logic [7:0] tag, input logic [31:0] data, input logic last, input logic error);
        rsp_tag = tag;
        rsp_data = data;
        rsp_last = last;
        rsp_error = error;
        rsp_valid = 1'b1;
        cycles(1);
        rsp_valid = 1'b0;
        rsp_last = 1'b0;
        rsp_error = 1'b0;
    endtask

    // Answers one request in full, in parts with gaps.
    task automatic serve;
        logic [63:0] address;
        integer      words, w;
        logic [7:0]  tag;
        take(address, words, tag);
        for (w = 0; w < words; w = w + 1) begin
            cycles($urandom(seed) % 3);
            send(tag, pattern(address + 4 * w), w == words - 1, 1'b0);
        end
        cycles(1);    // `done` is counted on the next edge
    endtask

    task automatic expect_fault(input logic [2:0] expected, input string what);
        cycles(2);
        check(fault && cause == expected && !cmd_ready && !req_valid, what);
        check(error_count == errors_before + 1, "counted");
        check(dones == 0, "no block given as done");
        cycles(1);
        flush = 1'b1;
        cycles(1);
        flush = 1'b0;
        cycles(1);
        check(!fault && cause == 0 && cmd_ready, "usable after a flush");
        errors_before = error_count;
    endtask

    // A bench that waits for something that never comes fails instead of hanging.
    initial begin
        #2_000_000 $fatal(1, "synwave_dma_reader_tb did not finish");
    end

    initial begin
        logic [63:0] address;
        integer      words, n;
        logic [7:0]  tag, old_tag;

        cycles(3);
        rst_n = 1'b1;
        errors_before = 0;

        // Good blocks, one of them across a 4 KiB boundary.
        command(64'h0000_0001_0000_1F80, 16'd384);
        requests = 0;
        while (dones == 0) serve;
        check(written == 96 && requests == 3 && !fault, "a whole block");
        for (n = 0; n < 20; n = n + 1) begin
            command(64'h2000 + 64 * ($urandom(seed) % 256), 16'd4 * (1 + $urandom(seed) % 256));
            while (dones == 0) serve;
            check(written == cmd_bytes / 4 && dones == 1 && !fault, "random block");
        end

        // Badly formed commands read nothing.
        requests = 0;
        command(64'h1004, 16'd64);
        expect_fault(3'd1, "misaligned");
        command(64'h1000, 16'd0);
        expect_fault(3'd2, "empty");
        command(64'h1000, 16'd1028);
        expect_fault(3'd2, "too long");
        command(64'h1000, 16'd66);
        expect_fault(3'd2, "not whole words");
        check(requests == 0, "nothing was read");

        // The request is never taken.
        command(64'h1000, 16'd64);
        cycles(LIMIT + 2);
        expect_fault(3'd3, "request not taken");

        // No answer, then a late one with the old tag: it is dropped.
        command(64'h1000, 16'd64);
        take(address, words, old_tag);
        cycles(LIMIT - 4);
        check(!fault, "still within the limit");
        cycles(8);
        check(fault && cause == 3'd3, "no answer");
        send(old_tag, pattern(address), 1'b0, 1'b0);
        check(written == 0, "late answer while in fault");
        expect_fault(3'd3, "timeout");
        command(64'h4000, 16'd64);
        take(address, words, tag);
        check(tag != old_tag, "a new tag");
        send(old_tag, 32'hDEAD_BEEF, 1'b0, 1'b0);
        check(written == 0 && !fault, "late answer of the old block");
        for (n = 0; n < words; n = n + 1) send(tag, pattern(address + 4 * n), n == words - 1, 1'b0);
        cycles(2);
        check(dones == 1 && written == 16, "the next block is clean");

        // Answer stops half way: the limit covers the whole block.
        command(64'h1000, 16'd64);
        take(address, words, tag);
        for (n = 0; n < 5; n = n + 1) send(tag, pattern(address + 4 * n), 1'b0, 1'b0);
        cycles(LIMIT + 2);
        expect_fault(3'd3, "partial answer");

        command(64'h1000, 16'd64);
        take(address, words, tag);
        send(tag, 32'd0, 1'b0, 1'b1);
        expect_fault(3'd4, "read error");
        check(written == 0, "nothing written from an error");

        command(64'h1000, 16'd64);
        take(address, words, tag);
        send(tag, pattern(address), 1'b1, 1'b0);
        expect_fault(3'd5, "short answer");

        command(64'h1000, 16'd64);
        take(address, words, tag);
        for (n = 0; n < words; n = n + 1) send(tag, pattern(address + 4 * n), 1'b0, 1'b0);
        expect_fault(3'd5, "long answer");

        // A flush in the middle leaves the block behind, without a fault.
        command(64'h1000, 16'd64);
        take(address, words, old_tag);
        flush = 1'b1;
        cycles(1);
        flush = 1'b0;
        send(old_tag, 32'hDEAD_BEEF, 1'b0, 1'b0);
        check(written == 0 && !fault && cmd_ready, "flushed");

        cycles(1);
        zero_cmd = 1'b1;
        cycles(1);
        zero_cmd = 1'b0;
        cycles(2);
        check(zero_fault && zero_cause == 3'd3 && !zero_req && !zero_done, "no time given, no read");

        $display("PASS synwave_dma_reader_tb");
        $finish;
    end
endmodule
