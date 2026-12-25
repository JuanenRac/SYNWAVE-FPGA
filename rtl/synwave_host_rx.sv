// =============================================================================
// SYNWAVE - rtl/synwave_host_rx.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Takes the frames of the inbound mailbox through rtl/synwave_frame_check.sv and frees it. By itself it acts on two
// messages only, the ones that need no reply to be safe: ENGINE_DISARM, which takes away and so asks for no session, boot
// or sequence, and HELLO, which opens a session when its identifier is another one and not zero. Nothing in this module
// arms or unmutes. Every frame with both CRCs right is also handed to rtl/synwave_msg_engine.sv, which applies the rules
// of the link and answers it; the mailbox is freed once the engine has decided. A frame the host marks as a response or
// an event is refused. Refused frames and the message types nothing here carries out are counted. Checked in simulation
// only.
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
    // The frame for the message engine: valid for one `clk`, its fields held until the next frame.
    output logic              msg_valid,
    output logic [15:0]       msg_refusal,
    output logic [15:0]       msg_type,
    output logic [31:0]       msg_sequence,
    output logic [31:0]       msg_transaction,
    output logic [63:0]       msg_boot,
    output logic [31:0]       msg_generation,
    output logic [127:0]      msg_words,       // the first four words of the payload, zero where there is none
    input  logic              engine_acting,
    // Orders and counters.
    output logic              disarm,          // one `clk`
    output logic              session_start,   // one `clk`
    output logic [31:0]       frames_ok,
    output logic [31:0]       frames_refused,
    output logic [31:0]       frames_unhandled,
    output logic [15:0]       last_result
);
    typedef enum logic [3:0] {IDLE, ASK_LENGTH, TAKE_LENGTH, ASK_WORD, SEND, JUDGE, HAND, HOLD, FREE, GONE} phase_t;
    phase_t      phase;
    logic [15:0] length, place;
    logic [63:0] session;
    wire  [63:0] offered = msg_words[127:64];

    logic        check_done, answerable;
    logic [15:0] result, message_type, flags;
    wire  [7:0]  byte_now = r_data[place[1:0]*8 +: 8];

    synwave_frame_check check (
        .clk(clk), .rst_n(rst_n), .in_valid(phase == SEND), .in_data(byte_now), .in_last(place + 16'd1 == length),
        .done(check_done), .result(result), .answerable(answerable), .message_type(message_type), .flags(flags),
        .sequence_number(msg_sequence), .transaction_id(msg_transaction), .boot_id(msg_boot), .generation(msg_generation)
    );

    assign r_addr = (phase == ASK_LENGTH || phase == TAKE_LENGTH) ? ADDR_W'(A_LENGTH) : ADDR_W'(place >> 2);
    assign r_free = phase == FREE;

    wire refused_flags = (flags & (FLAG_RESPONSE | FLAG_EVENT)) != 16'd0;

    assign msg_valid = phase == JUDGE && check_done && answerable;
    assign msg_refusal = result != RESULT_OK ? result : refused_flags ? RESULT_BAD_SCHEMA : RESULT_OK;
    assign msg_type = message_type;

    // Message types that are carried out here or by the engine.
    wire carried = message_type == MSG_ENGINE_DISARM || message_type == MSG_HELLO || message_type == MSG_HEARTBEAT ||
                   message_type == MSG_GET_STATUS || message_type == MSG_ENGINE_ARM_REQUEST ||
                   message_type == MSG_TX_ACTIVATE_REQUEST || message_type == MSG_FAULT_CLEAR_REQUEST ||
                   message_type == MSG_LEVEL_SET_REQUEST || message_type == MSG_LEVEL_CEILING_SET_REQUEST;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            phase <= IDLE;
            length <= 16'd0;
            place <= 16'd0;
            session <= 64'd0;
            msg_words <= '0;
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
                    msg_words <= '0;
                    phase <= ASK_WORD;
                end
                ASK_WORD: phase <= SEND;
                SEND: begin
                    // Bytes 40 to 55 of the frame: the first four words of the payload. A shorter one has its CRC there.
                    if (place >= 16'd40 && place < 16'd56 && place + 16'd4 < length)
                        msg_words[(place - 16'd40)*8 +: 8] <= byte_now;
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
                        else if (message_type == MSG_HELLO && offered != 64'd0 && offered != session) begin
                            session <= offered;
                            session_start <= 1'b1;
                        end
                        if (!carried) frames_unhandled <= frames_unhandled + 32'd1;
                    end
                    phase <= HAND;
                end
                HAND: phase <= HOLD;          // the engine has taken it
                HOLD: if (!engine_acting) phase <= FREE;
                FREE: phase <= GONE;
                default: phase <= IDLE;       // one clock for `full` to fall
            endcase
        end
    end
endmodule
