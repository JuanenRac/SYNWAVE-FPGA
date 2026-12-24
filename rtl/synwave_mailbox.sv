// =============================================================================
// SYNWAVE - rtl/synwave_mailbox.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// One-way frame mailbox of the control register bank: a buffer, a length, a doorbell (1 = full) and a count of frames.
// The writer side fills the buffer, writes the length and rings with 1; the reader side reads it and writes 0 to free it.
// While full, the writer changes nothing and each further ring is counted. A length out of range does not ring and is
// counted. A bus reset empties it. Use one instance for each direction. It moves bytes: it does not decode frames, and
// nothing in it arms or unmutes. Offsets and limits are parameters; the defaults are invented examples. Word addresses;
// read data one `clk` later. Not a PCIe endpoint; checked in simulation only.
module synwave_mailbox #(
    parameter int          WORDS      = 256,    // words of the buffer, from address 0
    parameter int          ADDR_W     = 10,
    parameter int          MIN_BYTES  = 4,
    parameter int          MAX_BYTES  = WORDS * 4,
    parameter int          A_LENGTH   = 'h300,  // word addresses
    parameter int          A_DOORBELL = 'h301,
    parameter int          A_COUNT    = 'h302,
    parameter int          A_REFUSED  = 'h303
) (
    input  logic              clk,
    input  logic              rst_n,
    // Writer side.
    input  logic              w_en,
    input  logic [ADDR_W-1:0] w_addr,
    input  logic [31:0]       w_data,
    input  logic [3:0]        w_strb,
    // Reader side: `r_free` is the write of 0 to the doorbell.
    input  logic [ADDR_W-1:0] r_addr,
    output logic [31:0]       r_data,
    input  logic              r_free,
    output logic              full
);
    logic [31:0] buffer [0:WORDS-1];
    logic [31:0] length_q, count_q, refused_q;

    wire in_buffer = w_addr < WORDS;
    wire ring = w_en && w_addr == A_DOORBELL && w_strb[0] && w_data[0];
    wire length_ok = length_q >= MIN_BYTES && length_q <= MAX_BYTES;

    integer i;
    always_ff @(posedge clk) begin
        if (rst_n && w_en && !full && in_buffer)
            for (i = 0; i < 4; i = i + 1)
                if (w_strb[i]) buffer[w_addr][i*8 +: 8] <= w_data[i*8 +: 8];
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            full <= 1'b0;
            length_q <= 32'd0;
            count_q <= 32'd0;
            refused_q <= 32'd0;
            r_data <= 32'd0;
        end else begin
            if (w_en && !full && w_addr == A_LENGTH)
                for (i = 0; i < 4; i = i + 1)
                    if (w_strb[i]) length_q[i*8 +: 8] <= w_data[i*8 +: 8];
            if (ring && !full && length_ok) begin
                full <= 1'b1;
                count_q <= count_q + 32'd1;
            end else if (ring) begin
                refused_q <= refused_q + 32'd1;
            end
            if (r_free && full) full <= 1'b0;
            if (r_addr < WORDS) r_data <= buffer[r_addr];
            else if (r_addr == A_LENGTH) r_data <= length_q;
            else if (r_addr == A_DOORBELL) r_data <= {31'd0, full};
            else if (r_addr == A_COUNT) r_data <= count_q;
            else if (r_addr == A_REFUSED) r_data <= refused_q;
            else r_data <= 32'd0;
        end
    end
endmodule
