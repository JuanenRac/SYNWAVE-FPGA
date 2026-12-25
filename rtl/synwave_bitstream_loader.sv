// =============================================================================
// SYNWAVE - rtl/synwave_bitstream_loader.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Takes a work image from the host word by word and hands it to the configuration port. It lives in the rescue image only.
// Registers, word offsets from the base of the block: 0x00 LOAD_CTRL (bit 0 start, bit 1 abort), 0x04 LOAD_STATUS (bits
// 7:0: 0 free, 1 receiving, 2 checking, 3 done, 4 error; bits 15:8 cause), 0x08 LOAD_LENGTH (bytes), 0x0C LOAD_CRC32C
// (expected), 0x10 LOAD_COUNT (bytes received), 0x14 LOAD_FIFO_FREE (words), 0x18 LOAD_DATA. Causes: 1 bad length, 2 the
// CRC does not match, 3 aborted, 4 time limit, 5 a word was lost (full or past the length), 6 the RF is not inhibited.
// `image_ok` is high only after a whole image whose CRC matched. The signature, the version and the compatibility of the
// image are checked by the host before the first byte: nothing here can. The configuration port is a stand-in (on the
// real part it is the internal configuration port of a partial reconfiguration, still to be chosen). Simulation only.
module synwave_bitstream_loader #(
    parameter int MAX_BYTES      = 9_730_652,  // a whole uncompressed image of the part
    parameter int DEPTH          = 16,         // words; a power of two
    parameter int TIMEOUT_CYCLES = 0           // without progress; 0 = no limit
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        rf_inhibited,
    input  logic        wr_en,
    input  logic [7:0]  wr_addr,
    input  logic [31:0] wr_data,
    input  logic [7:0]  rd_addr,
    output logic [31:0] rd_data,       // one `clk` after `rd_addr`
    output logic        cfg_start,     // one `clk`: a new image begins
    output logic        cfg_abort,     // one `clk`: what was sent must not be used
    output logic        cfg_valid,
    output logic [31:0] cfg_data,
    input  logic        cfg_ready,
    output logic        image_ok
);
    localparam int PTR = $clog2(DEPTH);
    localparam logic [31:0] POLYNOMIAL = 32'h82F6_3B78;
    localparam logic [2:0] FREE = 3'd0, RECEIVING = 3'd1, CHECKING = 3'd2, DONE = 3'd3, ERROR = 3'd4;
    localparam logic [7:0] NONE = 8'd0, BAD_LENGTH = 8'd1, BAD_CRC = 8'd2, ABORTED = 8'd3, TIME_LIMIT = 8'd4,
                           LOST_WORD = 8'd5, NOT_INHIBITED = 8'd6;

    function automatic logic [31:0] crc_word(input logic [31:0] crc, input logic [31:0] data);
        logic [31:0] next;
        next = crc;
        for (int b = 0; b < 4; b = b + 1) begin
            next = next ^ {24'd0, data[b*8 +: 8]};
            for (int i = 0; i < 8; i = i + 1) next = (next >> 1) ^ (POLYNOMIAL & {32{next[0]}});
        end
        return next;
    endfunction

    logic [2:0]  state;
    logic [7:0]  cause;
    logic [31:0] length, expected, count, crc, idle;
    logic [31:0] fifo [0:DEPTH-1];
    logic [PTR:0] head, tail;

    wire [PTR:0] used = head - tail;
    localparam logic [PTR:0] SIZE = DEPTH;
    wire         room = used < SIZE;
    wire         busy = state == RECEIVING || state == CHECKING;
    wire         ctrl = wr_en && wr_addr == 8'h00;
    wire         start = ctrl && wr_data[0] && !wr_data[1] && !busy;
    wire         abort = ctrl && wr_data[1] && busy;
    wire         data_write = wr_en && wr_addr == 8'h18 && state != FREE && state != DONE && state != ERROR;
    wire         take = data_write && state == RECEIVING && room && count < length;
    wire         lost = data_write && !take;
    wire         give = cfg_valid && cfg_ready;
    wire         late = TIMEOUT_CYCLES > 0 && busy && idle >= TIMEOUT_CYCLES;

    assign cfg_valid = busy && head != tail;
    assign cfg_data = fifo[tail[PTR-1:0]];
    assign image_ok = state == DONE;

    always_ff @(posedge clk) begin
        if (rst_n && take) fifo[head[PTR-1:0]] <= wr_data;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= FREE;
            cause <= NONE;
            length <= 32'd0;
            expected <= 32'd0;
            count <= 32'd0;
            crc <= 32'hFFFF_FFFF;
            idle <= 32'd0;
            head <= '0;
            tail <= '0;
            cfg_start <= 1'b0;
            cfg_abort <= 1'b0;
            rd_data <= 32'd0;
        end else begin
            cfg_start <= 1'b0;
            cfg_abort <= 1'b0;
            if (wr_en && !busy && wr_addr == 8'h08) length <= wr_data;
            if (wr_en && !busy && wr_addr == 8'h0C) expected <= wr_data;

            if (start) begin
                count <= 32'd0;
                crc <= 32'hFFFF_FFFF;
                idle <= 32'd0;
                head <= '0;
                tail <= '0;
                if (!rf_inhibited) begin
                    state <= ERROR;
                    cause <= NOT_INHIBITED;
                end else if (length == 32'd0 || length[1:0] != 2'd0 || length > MAX_BYTES) begin
                    state <= ERROR;
                    cause <= BAD_LENGTH;
                end else begin
                    state <= RECEIVING;
                    cause <= NONE;
                    cfg_start <= 1'b1;
                end
            end else if (abort || lost || late || (busy && !rf_inhibited)) begin
                state <= ERROR;
                cause <= abort ? ABORTED : lost ? LOST_WORD : late ? TIME_LIMIT : NOT_INHIBITED;
                head <= '0;
                tail <= '0;
                cfg_abort <= 1'b1;
            end else begin
                if (busy) idle <= take || give ? 32'd0 : idle + 32'd1;
                if (take) begin
                    head <= head + 1'b1;
                    count <= count + 32'd4;
                    crc <= crc_word(crc, wr_data);
                    if (count + 32'd4 == length) state <= CHECKING;
                end
                if (give) tail <= tail + 1'b1;
                if (state == CHECKING && head == tail) begin
                    if (~crc == expected) begin
                        state <= DONE;
                    end else begin
                        state <= ERROR;
                        cause <= BAD_CRC;
                        cfg_abort <= 1'b1;
                    end
                end
            end

            case (rd_addr)
                8'h04: rd_data <= {16'd0, cause, 5'd0, state};
                8'h08: rd_data <= length;
                8'h0C: rd_data <= expected;
                8'h10: rd_data <= count;
                8'h14: rd_data <= 32'(DEPTH) - 32'(used);
                default: rd_data <= 32'd0;
            endcase
        end
    end
endmodule
