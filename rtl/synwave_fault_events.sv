// =============================================================================
// SYNWAVE - rtl/synwave_fault_events.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Writes one FAULT_EVENT frame into an outbound mailbox for each fault that becomes latched: header of 40 bytes, payload
// of 24 and CRC-32C, with the numbers of rtl/synwave_frame_pkg.sv. The fault code is the number of the cause (its bit);
// severity CRITICAL, marked as latched and safety. The raw code of cause 6 says which mute fault it was: 1 signal heard
// while muted, 2 blind detector (silent while emitting). A full mailbox makes it wait; nothing is lost. A fault that is
// cleared and latched again is sent again, and after a bus reset what is still latched is sent once more. It only
// reports. Proposed contract; checked in simulation only.
module synwave_fault_events
    import synwave_frame_pkg::*;
#(
    parameter int ADDR_W     = 11,
    parameter int A_LENGTH   = 'h500,
    parameter int A_DOORBELL = 'h501
) (
    input  logic              clk,
    input  logic              rst_n,
    input  logic [12:0]       latched,        // already in `clk`
    input  logic              mute_blind,
    input  logic [31:0]       event_count,
    input  logic [63:0]       event_us,       // monotonic time of that event
    input  logic [63:0]       boot_id,
    input  logic [31:0]       generation,
    // Writer side of the mailbox, shared with the replies of the message engine.
    input  logic              hold,           // another writer is in the buffer: do not start
    output logic              wants,          // writing, or about to start
    input  logic [31:0]       sequence_next,  // number of the next frame to the host
    output logic              sequence_taken,
    input  logic              full,
    output logic              w_en,
    output logic [ADDR_W-1:0] w_addr,
    output logic [31:0]       w_data
);
    localparam int WORDS = 17;                // 40 + 24 + 4 bytes

    function automatic logic [31:0] crc_word(input logic [31:0] crc, input logic [31:0] data);
        logic [31:0] next;
        next = crc;
        for (int b = 0; b < 4; b = b + 1) begin
            next = next ^ {24'd0, data[b*8 +: 8]};
            for (int i = 0; i < 8; i = i + 1)
                next = (next >> 1) ^ (CRC32C_POLYNOMIAL & {32{next[0]}});
        end
        return next;
    endfunction

    typedef enum logic [1:0] {IDLE, BUILD, LENGTH, RING} phase_t;
    phase_t      phase;
    logic [12:0] sent;
    logic [4:0]  code, index;
    logic [31:0] sequence_q, number_q, raw_q, generation_q;
    logic [63:0] us_q, boot_q;
    logic [31:0] head_crc, frame_crc;

    wire [12:0] pending = latched & ~sent;
    wire        start = phase == IDLE && pending != 13'd0 && !full && !hold;
    assign wants = phase != IDLE || (pending != 13'd0 && !full);
    assign sequence_taken = start;

    function automatic logic [4:0] lowest(input logic [12:0] bits);
        lowest = 5'd0;
        for (int i = 12; i >= 0; i = i - 1)
            if (bits[i]) lowest = i[4:0];
    endfunction

    wire [31:0] head_sum = ~crc_word(head_crc, 32'd0);  // CRC of the header with its own field at zero

    logic [31:0] word;
    always @* begin
        case (index)
            5'd0: word = MAGIC;
            5'd1: word = {16'(PROTOCOL_MINOR), 16'(PROTOCOL_MAJOR)};
            5'd2: word = {FLAG_EVENT, MSG_FAULT_EVENT};
            5'd3: word = 32'd24;
            5'd4: word = sequence_q;
            5'd5: word = 32'd0;                                 // no transaction
            5'd6: word = boot_q[31:0];
            5'd7: word = boot_q[63:32];
            5'd8: word = generation_q;
            5'd9: word = head_sum;
            5'd10: word = {27'd0, code};
            5'd11: word = {16'd3, 16'd3};                       // latched and safety; CRITICAL
            5'd12: word = number_q;
            5'd13: word = raw_q;
            5'd14: word = us_q[31:0];
            5'd15: word = us_q[63:32];
            default: word = ~frame_crc;
        endcase
    end

    assign w_en = phase != IDLE && !full;
    assign w_addr = phase == LENGTH ? ADDR_W'(A_LENGTH) : phase == RING ? ADDR_W'(A_DOORBELL) : ADDR_W'(index);
    assign w_data = phase == LENGTH ? 32'd68 : phase == RING ? 32'd1 : word;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            phase <= IDLE;
            sent <= 13'd0;
            code <= 5'd0;
            index <= 5'd0;
            sequence_q <= 32'd0;
            number_q <= 32'd0;
            raw_q <= 32'd0;
            generation_q <= 32'd0;
            us_q <= 64'd0;
            boot_q <= 64'd0;
            head_crc <= 32'hFFFF_FFFF;
            frame_crc <= 32'hFFFF_FFFF;
        end else begin
            sent <= sent & latched;
            case (phase)
                IDLE: if (start) begin
                    code <= lowest(pending);
                    index <= 5'd0;
                    sequence_q <= sequence_next;
                    number_q <= event_count;
                    raw_q <= lowest(pending) == 5'd6 ? (mute_blind ? 32'd2 : 32'd1) : 32'd0;
                    generation_q <= generation;
                    us_q <= event_us;
                    boot_q <= boot_id;
                    head_crc <= 32'hFFFF_FFFF;
                    frame_crc <= 32'hFFFF_FFFF;
                    phase <= BUILD;
                end
                BUILD: if (!full) begin
                    if (index < 5'd9) head_crc <= crc_word(head_crc, word);
                    frame_crc <= crc_word(frame_crc, word);
                    if (index == 5'(WORDS - 1)) phase <= LENGTH;
                    else index <= index + 5'd1;
                end
                LENGTH: if (!full) phase <= RING;
                default: if (!full) begin
                    sent[code[3:0]] <= 1'b1;
                    phase <= IDLE;
                end
            endcase
        end
    end
endmodule
