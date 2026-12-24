// =============================================================================
// SYNWAVE - rtl/synwave_dma_reader.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Reads one block of one channel from host memory, with a time limit. The block is split in requests that do not cross a
// 4 KiB boundary, one outstanding at a time, each with its own tag. A block that is not complete TIMEOUT_CYCLES after it
// was taken, a response with an error, or a response of another length than asked, puts the channel in fault; a badly
// formed command does so before anything is read. In fault no command is taken and nothing is written until `flush`; an
// answer that arrives late carries an old tag and is dropped. Left at zero, the time limit faults every read. One instance
// per channel, so data of one channel cannot reach another. The request and response ports are a simple stand-in for a
// bus endpoint, which is not part of this repository. It touches nothing of the RF path. Checked in simulation only.
module synwave_dma_reader #(
    parameter int TIMEOUT_CYCLES = 0,
    parameter int MAX_REQUEST    = 128,   // bytes; a power of two, at least 4
    parameter int MAX_BYTES      = 4096,
    parameter int ALIGN          = 64
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        flush,
    input  logic        cmd_valid,
    output logic        cmd_ready,
    input  logic [63:0] cmd_addr,
    input  logic [15:0] cmd_bytes,
    output logic        req_valid,
    input  logic        req_ready,
    output logic [63:0] req_addr,
    output logic [15:0] req_bytes,
    output logic [7:0]  req_tag,
    input  logic        rsp_valid,
    input  logic [7:0]  rsp_tag,
    input  logic [31:0] rsp_data,
    input  logic        rsp_last,
    input  logic        rsp_error,
    output logic        wr_valid,      // words of the block, in order
    output logic [13:0] wr_index,
    output logic [31:0] wr_data,
    output logic        done,          // one `clk`: the whole block is written
    output logic        fault,
    output logic [2:0]  cause,
    output logic [31:0] error_count
);
    localparam logic [2:0] CAUSE_NONE = 3'd0;
    localparam logic [2:0] CAUSE_ALIGN = 3'd1;
    localparam logic [2:0] CAUSE_LENGTH = 3'd2;
    localparam logic [2:0] CAUSE_TIMEOUT = 3'd3;
    localparam logic [2:0] CAUSE_READ = 3'd4;
    localparam logic [2:0] CAUSE_SIZE = 3'd5;   // answered with more or fewer words than asked

    typedef enum logic [1:0] {IDLE, ASK, WAIT} phase_t;
    phase_t      phase;
    logic [63:0] address;
    logic [15:0] left;          // bytes still to ask for or receive
    logic [15:0] part;          // bytes of the request in flight not yet received
    logic [31:0] age;

    wire [15:0] to_page = 16'd4096 - {4'd0, address[11:0]};
    wire [15:0] limit = to_page < MAX_REQUEST ? to_page : MAX_REQUEST;
    wire [15:0] size = left < limit ? left : limit;

    wire bad_align = (cmd_addr & (ALIGN - 1)) != 0;
    wire bad_length = cmd_bytes == 0 || cmd_bytes > MAX_BYTES || cmd_bytes[1:0] != 0;

    wire expired = phase != IDLE && age >= TIMEOUT_CYCLES;
    wire accept = phase == WAIT && !expired && rsp_valid && rsp_tag == req_tag;
    wire wrong_size = accept && !rsp_error && (rsp_last != (part == 16'd4));

    assign cmd_ready = phase == IDLE && !fault && !flush;
    // A request that is on the bus stays up until it is taken or the time is over.
    assign req_valid = phase == ASK && !expired;
    assign req_addr = address;
    assign req_bytes = size;

    assign wr_valid = accept && !rsp_error && !wrong_size;
    assign wr_data = rsp_data;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            phase <= IDLE;
            address <= 64'd0;
            left <= 16'd0;
            part <= 16'd0;
            age <= 32'd0;
            req_tag <= 8'd0;
            wr_index <= 14'd0;
            done <= 1'b0;
            fault <= 1'b0;
            cause <= CAUSE_NONE;
            error_count <= 32'd0;
        end else begin
            done <= 1'b0;
            if (flush) begin
                // The tag keeps counting, so what was in flight is not taken for the next block.
                phase <= IDLE;
                fault <= 1'b0;
                cause <= CAUSE_NONE;
                if (phase != IDLE) req_tag <= req_tag + 8'd1;
            end else if (cmd_valid && cmd_ready) begin
                address <= cmd_addr;
                left <= cmd_bytes;
                age <= 32'd0;
                wr_index <= 14'd0;
                if (bad_align || bad_length) begin
                    fault <= 1'b1;
                    cause <= bad_align ? CAUSE_ALIGN : CAUSE_LENGTH;
                    error_count <= error_count + 32'd1;
                end else begin
                    phase <= ASK;
                end
            end else if (expired || (accept && (rsp_error || wrong_size))) begin
                phase <= IDLE;
                fault <= 1'b1;
                cause <= expired ? CAUSE_TIMEOUT : rsp_error ? CAUSE_READ : CAUSE_SIZE;
                error_count <= error_count + 32'd1;
                req_tag <= req_tag + 8'd1;
            end else begin
                if (phase != IDLE) age <= age + 32'd1;
                if (phase == ASK && req_ready) begin
                    part <= size;
                    phase <= WAIT;
                end
                if (wr_valid) begin
                    wr_index <= wr_index + 14'd1;
                    part <= part - 16'd4;
                    left <= left - 16'd4;
                    address <= address + 64'd4;
                    if (part == 16'd4) begin
                        req_tag <= req_tag + 8'd1;
                        if (left == 16'd4) begin
                            phase <= IDLE;
                            done <= 1'b1;
                        end else begin
                            phase <= ASK;
                        end
                    end
                end
            end
        end
    end
endmodule
