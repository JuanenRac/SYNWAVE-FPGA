// =============================================================================
// SYNWAVE - rtl/synwave_host_rx.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Takes the frames of the inbound mailbox through rtl/synwave_frame_check.sv and frees it. It acts on two messages only,
// the ones that need no reply to be safe: ENGINE_DISARM, which takes away and so asks for no session, boot or sequence,
// and HELLO, which opens a session when its identifier is another one and not zero. Every other message is counted as not
// handled and does nothing; no frame arms or unmutes. A frame the host marks as a response or an event is refused.
// Refused frames are counted and the last result can be read. Checked in simulation only.
module synwave_host_rx
    import synwave_frame_pkg::*;
#(
    parameter int ADDR_W     = 11,
    parameter int A_LENGTH   = 'h500
) (
    input  logic              clk,
    input  logic              rst_n,
    // Reader side of the mailbox.
    input  logic              full,
    output logic [ADDR_W-1:0] r_addr,
    input  logic [31:0]       r_data,
    output logic              r_free,
    // Orders and counters.
    output logic              disarm,          // one `clk`
    output logic              session_start,   // one `clk`
    output logic [31:0]       frames_ok,
    output logic [31:0]       frames_refused,
    output logic [31:0]       frames_unhandled,
    output logic [15:0]       last_result
);
    typedef enum logic [2:0] {IDLE, ASK_LENGTH, TAKE_LENGTH, ASK_WORD, SEND, JUDGE, FREE, GONE} phase_t;
    phase_t      phase;
    logic [15:0] length, place;
    logic [63:0] session, offered;

    logic        check_done, answerable;
    logic [15:0] result, message_type, flags;
    wire  [7:0]  byte_now = r_data[place[1:0]*8 +: 8];

    synwave_frame_check check (
        .clk(clk), .rst_n(rst_n), .in_valid(phase == SEND), .in_data(byte_now), .in_last(place + 16'd1 == length),
        .done(check_done), .result(result), .answerable(answerable), .message_type(message_type), .flags(flags),
        .sequence_number(), .transaction_id(), .boot_id(), .generation()
    );

    assign r_addr = (phase == ASK_LENGTH || phase == TAKE_LENGTH) ? ADDR_W'(A_LENGTH) : ADDR_W'(place >> 2);
    assign r_free = phase == FREE;

    wire refused_flags = (flags & (FLAG_RESPONSE | FLAG_EVENT)) != 16'd0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            phase <= IDLE;
            length <= 16'd0;
            place <= 16'd0;
            session <= 64'd0;
            offered <= 64'd0;
            disarm <= 1'b0;
            session_start <= 1'b0;
            frames_ok <= 32'd0;
            frames_refused <= 32'd0;
            frames_unhandled <= 32'd0;
            last_result <= RESULT_OK;
        end else begin
            disarm <= 1'b0;
            session_start <= 1'b0;
            case (phase)
                IDLE: if (full) phase <= ASK_LENGTH;
                ASK_LENGTH: phase <= TAKE_LENGTH;
                TAKE_LENGTH: begin
                    length <= r_data[15:0];
                    place <= 16'd0;
                    offered <= 64'd0;
                    phase <= ASK_WORD;
                end
                ASK_WORD: phase <= SEND;
                SEND: begin
                    // The host session identifier of HELLO: bytes 8 to 15 of the payload.
                    if (place >= 16'd48 && place < 16'd56) offered[(place - 16'd48)*8 +: 8] <= byte_now;
                    place <= place + 16'd1;
                    phase <= place + 16'd1 == length ? JUDGE : ASK_WORD;
                end
                JUDGE: if (check_done) begin
                    if (result != RESULT_OK || refused_flags) begin
                        frames_refused <= frames_refused + 32'd1;
                        last_result <= result != RESULT_OK ? result : RESULT_BAD_SCHEMA;
                    end else begin
                        frames_ok <= frames_ok + 32'd1;
                        last_result <= RESULT_OK;
                        if (message_type == MSG_ENGINE_DISARM) disarm <= 1'b1;
                        else if (message_type == MSG_HELLO) begin
                            if (offered != 64'd0 && offered != session) begin
                                session <= offered;
                                session_start <= 1'b1;
                            end
                        end else frames_unhandled <= frames_unhandled + 32'd1;
                    end
                    phase <= FREE;
                end
                FREE: phase <= GONE;
                default: phase <= IDLE;       // one clock for `full` to fall
            endcase
        end
    end
endmodule
