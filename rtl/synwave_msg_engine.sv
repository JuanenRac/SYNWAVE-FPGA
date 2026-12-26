// =============================================================================
// SYNWAVE - rtl/synwave_msg_engine.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The message engine of the host link, in the bus clock. It takes the frames that rtl/synwave_host_rx.sv could trust,
// applies the rules of session, boot, sequence and transaction, hands the orders to the logic that carries them out and
// writes one reply for each message: HELLO_ACK, STATUS_REPLY, the replies to arm, activate, disarm, fault clear, level
// and level ceiling, or a NACK with the reason. With `engine_enable` low (the factory state) arming, activating, level
// changes and fault clearing are answered NOT_READY: no frame can put anything on air. DISARM waits for no session, boot
// or sequence. The same order repeated with its transaction is answered again and not carried out twice. A reply that
// cannot be written because the host has not read the one before is dropped when the next frame comes; the host repeats
// the order. The numbers come from synwave_frame_pkg.sv. Checked in simulation only: not synthesised or timed.
module synwave_msg_engine
    import synwave_frame_pkg::*;
#(
    parameter int ADDR_W      = 11,
    parameter int A_LENGTH    = 'h500,
    parameter int A_DOORBELL  = 'h501,
    parameter int CHANNELS    = 4,
    parameter int BUS_PER_MS  = 125_000,   // `clk` cycles of one millisecond, for the validity of an arm
    parameter int ORDER_WAIT  = 1024,      // `clk` cycles the guard has to answer an order
    parameter int WATCHDOG_MS = 0,         // told to the host in HELLO_ACK; 0 = not known
    parameter int RESCUE      = 0          // 1: the rescue image, which carries out no order but DISARM
) (
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic                    engine_enable,    // configuration; off by default
    // One frame taken from the host, its two CRCs right.
    input  logic                    msg_valid,        // one `clk`
    input  logic [15:0]             msg_refusal,      // RESULT_OK or why the frame is refused
    input  logic [15:0]             msg_type,
    input  logic [31:0]             msg_sequence,
    input  logic [31:0]             msg_transaction,
    input  logic [63:0]             msg_boot,
    input  logic [31:0]             msg_generation,
    input  logic [127:0]            msg_words,        // the first four words of the payload
    output logic                    acting,           // the next frame waits while this is high
    // Context.
    input  logic [63:0]             boot_id,
    input  logic [31:0]             generation,
    // State of the gate, each already in `clk`.
    input  logic                    armed_state,
    input  logic                    tx_enable,
    input  logic [31:0]             inhibit_reason,
    input  logic                    over_ceiling,
    input  logic                    muted,
    input  logic [12:0]             fault_latched,
    input  logic [31:0]             uptime_s,
    // Orders to the guard: levels, held while asked for.
    output logic                    arm_order,
    output logic                    tx_order,
    // Ceiling, level and fault clear: a request pulse, then `done` with its result.
    output logic                    ceiling_go,
    output logic [31:0]             ceiling_value,
    input  logic                    ceiling_answer,
    input  logic [1:0]              ceiling_result,   // 0 stored, 1 not disarmed, 2 not muted, 3 out of range
    input  logic [31:0]             ceiling_stored,
    output logic                    level_go,
    output logic [7:0]              level_channel,    // 255 = the sum
    output logic [31:0]             level_gain,
    output logic [15:0]             level_ramp_ms,    // time of the change, 20 to 10000
    input  logic                    level_answer,
    input  logic [1:0]              level_result,     // 0 applied, 1 no ceiling, 2 above it
    input  logic [31:0]             committed_sum,    // what the committed configuration loaded: never go above it
    input  logic [CHANNELS*32-1:0]  committed_gain,
    input  logic [CHANNELS-1:0]     committed_active,
    output logic                    clear_go,
    output logic [31:0]             clear_bits,
    output logic [31:0]             clear_event,
    input  logic                    clear_answer,
    input  logic [1:0]              clear_result,     // 0 cleared, 1 not allowed, 2 not seen, 3 cause present
    input  logic                    clear_muted,
    input  logic [12:0]             clear_left,
    // Outbound mailbox.
    input  logic                    full,
    input  logic                    others_want,      // another writer of the mailbox is busy or about to start
    output logic                    owning,
    output logic                    w_en,
    output logic [ADDR_W-1:0]       w_addr,
    output logic [31:0]             w_data,
    input  logic [31:0]             sequence_next,    // number of the next frame to the host
    output logic                    sequence_taken,   // one `clk`
    output logic [31:0]             replies_dropped
);
    localparam int PAY_WORDS = 14;                    // the largest reply, STATUS_REPLY, is 56 bytes
    localparam logic [31:0] NO_FIELD = 32'hFFFF_FFFF;
    localparam logic [3:0] STATE_DISARMED = 4'd3, STATE_ARMED = 4'd9, STATE_TX = 4'd10, STATE_FAULT = 4'd11;
    localparam logic [3:0] STATE_DISCOVERY = 4'd1;

    typedef enum logic [3:0] {
        IDLE, DECIDE, ARM_WAIT, TX_WAIT, CEIL_WAIT, LEVEL_WAIT, CLEAR_WAIT, ROOM, BUILD, LENGTH, RING
    } phase_t;
    phase_t phase;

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

    // The frame being handled.
    logic [15:0]  refusal_q, type_q;
    logic [31:0]  seq_q, txn_q, gen_q;
    logic [63:0]  boot_q;
    logic [127:0] words_q;
    wire [31:0]   w0 = words_q[31:0], w1 = words_q[63:32], w2 = words_q[95:64], w3 = words_q[127:96];
    wire [63:0]   offered_session = {w3, w2};

    // Session, sequence and transactions.
    logic [63:0]  session;
    logic [31:0]  last_sequence, last_txn;
    logic         gap;                                // a jump of the sequence: read the state before arming
    logic [15:0]  last_type, last_reply_type;
    logic [127:0] last_words;
    logic [PAY_WORDS*32-1:0] last_reply;
    logic [7:0]   last_reply_bytes;

    // The reply being built.
    logic [PAY_WORDS*32-1:0] pay;
    logic [15:0]  reply_type;
    logic [7:0]   reply_bytes, index;
    logic [31:0]  reply_seq, head_crc, frame_crc;

    // The arm in force.
    logic [31:0]  arm_id, validity_ms, armed_ms, ms_count, wait_count;
    logic         arm_live;                           // the guard was seen armed

    wire [31:0] ahead = seq_q - last_sequence;
    wire        jumped = gap || ahead != 32'd1;          // with the frame in hand
    wire [31:0] causes = inhibit_reason & 32'hFFFF_FFFE;
    wire [3:0]  state_now = RESCUE != 0 ? STATE_DISCOVERY : |fault_latched ? STATE_FAULT : tx_enable ? STATE_TX
                                                               : armed_state ? STATE_ARMED : STATE_DISARMED;
    wire is_order = type_q == MSG_ENGINE_ARM_REQUEST || type_q == MSG_TX_ACTIVATE_REQUEST ||
                    type_q == MSG_FAULT_CLEAR_REQUEST || type_q == MSG_LEVEL_SET_REQUEST ||
                    type_q == MSG_LEVEL_CEILING_SET_REQUEST;

    function automatic logic [15:0] cause_result(input logic [31:0] bits);
        if (bits == 32'd0) return RESULT_OK;
        if (bits[6]) return RESULT_FAULT_LATCHED;
        if (bits[3]) return RESULT_INTERLOCK_ACTIVE;
        if (bits[2]) return RESULT_CLOCK_UNLOCKED;
        if (bits[8]) return RESULT_EXTERNAL_REF_REQUIRED;
        return RESULT_NOT_READY;
    endfunction

    // The 20 bytes every answer begins with, as the first words of the payload.
    function automatic logic [PAY_WORDS*32-1:0] prefix(input logic [15:0] result, input logic [15:0] detail,
                                                       input logic [31:0] failing);
        prefix = '0;
        prefix[31:0] = {detail, result};
        prefix[63:32] = seq_q;
        prefix[95:64] = failing;
        prefix[127:96] = generation;
    endfunction

    // Starts a reply; an order keeps it to answer a repetition of its transaction with the same bytes.
    task automatic answer(input logic [15:0] kind, input logic [PAY_WORDS*32-1:0] body, input logic [7:0] bytes);
        reply_type <= kind;
        pay <= body;
        reply_bytes <= bytes;
        if (kind == MSG_ENGINE_ARM_REPLY || kind == MSG_TX_ACTIVATE_REPLY || kind == MSG_FAULT_CLEAR_REPLY ||
            kind == MSG_LEVEL_SET_REPLY || kind == MSG_LEVEL_CEILING_SET_REPLY) begin
            last_txn <= txn_q;
            last_type <= type_q;
            last_words <= words_q;
            last_reply_type <= kind;
            last_reply <= body;
            last_reply_bytes <= bytes;
        end
        phase <= ROOM;
    endtask

    task automatic refuse(input logic [15:0] result, input logic [15:0] detail);
        answer(MSG_NACK, prefix(result, detail, NO_FIELD), 8'd20);
    endtask

    task automatic answer_arm(input logic [15:0] result, input logic [31:0] id, input logic [31:0] bits);
        logic [PAY_WORDS*32-1:0] body;
        body = prefix(result, 16'd0, NO_FIELD);
        body[5*32 +: 32] = id;
        body[6*32 +: 32] = bits;
        answer(MSG_ENGINE_ARM_REPLY, body, 8'd28);
    endtask

    task automatic answer_word(input logic [15:0] kind, input logic [15:0] result, input logic [31:0] failing,
                               input logic [31:0] value);
        logic [PAY_WORDS*32-1:0] body;
        body = prefix(result, 16'd0, failing);
        body[5*32 +: 32] = value;
        answer(kind, body, 8'd24);
    endtask

    task automatic answer_clear(input logic [15:0] result, input logic [12:0] left, input logic [3:0] state);
        logic [PAY_WORDS*32-1:0] body;
        body = prefix(result, 16'd0, NO_FIELD);
        body[5*32 +: 32] = {19'd0, left};
        body[6*32 +: 32] = {28'd0, state};
        answer(MSG_FAULT_CLEAR_REPLY, body, 8'd28);
    endtask

    task automatic drop_arm;
        arm_order <= 1'b0;
        tx_order <= 1'b0;
        arm_live <= 1'b0;
        arm_id <= 32'd0;
    endtask

    // What the level request asks for, against what the committed configuration loaded.
    wire [7:0]  asked_channel = w0[7:0];
    wire [15:0] asked_ramp = w0[31:16];
    logic       level_known;
    logic [31:0] level_top;
    always @* begin
        level_known = asked_channel == 8'd255;
        level_top = committed_sum;
        for (int c = 0; c < CHANNELS; c = c + 1)
            if (asked_channel == 8'(c) && committed_active[c]) begin
                level_known = 1'b1;
                level_top = committed_gain[c*32 +: 32];
            end
    end

    // ------------------------------------------------------------------------------------------------ frame out
    wire [31:0] head_sum = ~crc_word(head_crc, 32'd0);
    wire [7:0]  total_words = 8'd10 + {2'd0, reply_bytes[7:2]};   // header and payload, without the last CRC
    logic [31:0] word;
    always @* begin
        case (index)
            8'd0: word = MAGIC;
            8'd1: word = {16'(PROTOCOL_MINOR), 16'(PROTOCOL_MAJOR)};
            8'd2: word = {FLAG_RESPONSE, reply_type};
            8'd3: word = {24'd0, reply_bytes};
            8'd4: word = reply_seq;
            8'd5: word = txn_q;
            8'd6: word = boot_id[31:0];
            8'd7: word = boot_id[63:32];
            8'd8: word = generation;
            8'd9: word = head_sum;
            default: begin
                if (index == total_words) word = ~frame_crc;
                else word = pay[(index - 8'd10)*32 +: 32];
            end
        endcase
    end

    wire writing = phase == BUILD || phase == LENGTH || phase == RING;
    assign owning = writing;
    assign w_en = writing && !full;
    assign w_addr = phase == LENGTH ? ADDR_W'(A_LENGTH) : phase == RING ? ADDR_W'(A_DOORBELL) : ADDR_W'(index);
    assign w_data = phase == LENGTH ? {22'd0, total_words + 8'd1, 2'b00} : phase == RING ? 32'd1 : word;
    assign sequence_taken = phase == ROOM && !full && !others_want && !msg_valid;
    assign acting = phase != IDLE && phase != ROOM;

    // ------------------------------------------------------------------------------------------------ decisions
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            phase <= IDLE;
            refusal_q <= RESULT_OK;
            type_q <= 16'd0;
            seq_q <= 32'd0;
            txn_q <= 32'd0;
            gen_q <= 32'd0;
            boot_q <= 64'd0;
            words_q <= '0;
            session <= 64'd0;
            last_sequence <= 32'd0;
            gap <= 1'b0;
            last_txn <= 32'd0;
            last_type <= 16'd0;
            last_words <= '0;
            last_reply_type <= 16'd0;
            last_reply <= '0;
            last_reply_bytes <= 8'd0;
            pay <= '0;
            reply_type <= 16'd0;
            reply_bytes <= 8'd0;
            reply_seq <= 32'd0;
            index <= 8'd0;
            head_crc <= 32'hFFFF_FFFF;
            frame_crc <= 32'hFFFF_FFFF;
            arm_order <= 1'b0;
            tx_order <= 1'b0;
            arm_live <= 1'b0;
            arm_id <= 32'd0;
            validity_ms <= 32'd0;
            armed_ms <= 32'd0;
            ms_count <= 32'd0;
            wait_count <= 32'd0;
            ceiling_go <= 1'b0;
            ceiling_value <= 32'd0;
            level_go <= 1'b0;
            level_channel <= 8'd0;
            level_gain <= 32'd0;
            level_ramp_ms <= 16'd0;
            clear_go <= 1'b0;
            clear_bits <= 32'd0;
            clear_event <= 32'd0;
            replies_dropped <= 32'd0;
        end else begin
            ceiling_go <= 1'b0;
            level_go <= 1'b0;
            clear_go <= 1'b0;

            // An arm that is not activated within its validity is given up; one the guard dropped is forgotten.
            if (arm_order && !tx_order && phase != ARM_WAIT && phase != TX_WAIT) begin
                if (ms_count + 32'd1 >= BUS_PER_MS) begin
                    ms_count <= 32'd0;
                    armed_ms <= armed_ms + 32'd1;
                    if (armed_ms + 32'd1 >= validity_ms) drop_arm;
                end else begin
                    ms_count <= ms_count + 32'd1;
                end
            end
            if (arm_live && !armed_state) drop_arm;

            case (phase)
                IDLE: ;
                DECIDE: begin
                    phase <= IDLE;
                    if (refusal_q != RESULT_OK) begin
                        refuse(refusal_q, 16'd0);
                    end else if (type_q == MSG_ENGINE_DISARM) begin
                        drop_arm;
                        answer(MSG_ENGINE_DISARM_ACK, prefix(RESULT_OK, 16'd0, NO_FIELD), 8'd20);
                    end else if (type_q == MSG_HELLO) begin
                        if (offered_session == 64'd0) begin
                            refuse(RESULT_OUT_OF_RANGE, 16'd0);
                        end else begin : hello
                            logic [PAY_WORDS*32-1:0] body;
                            if (offered_session != session) begin
                                session <= offered_session;
                                last_txn <= 32'd0;
                                gap <= 1'b0;
                            end
                            last_sequence <= seq_q;
                            body = prefix(RESULT_OK, 16'd0, NO_FIELD);
                            body[9*32 +: 32] = 32'(MAX_PAYLOAD_BYTES);
                            body[10*32 +: 32] = 32'(WATCHDOG_MS);
                            body[11*32 +: 32] = {19'd0, fault_latched};
                            answer(MSG_HELLO_ACK, body, 8'd48);
                        end
                    end else if (session == 64'd0) begin
                        refuse(RESULT_NOT_READY, 16'd0);
                    end else if (boot_q != boot_id) begin
                        refuse(RESULT_STALE_CONTEXT, 16'd0);
                    end else if (ahead == 32'd0 || ahead[31]) begin
                        phase <= IDLE;                             // old or repeated: nothing is said
                    end else begin
                        gap <= jumped;
                        last_sequence <= seq_q;
                        if (type_q == MSG_HEARTBEAT) begin
                            phase <= IDLE;                         // it informs; only the register renews the watchdog
                        end else if (type_q == MSG_GET_STATUS) begin : status
                            logic [PAY_WORDS*32-1:0] body;
                            gap <= 1'b0;
                            body = prefix(RESULT_OK, 16'd0, NO_FIELD);
                            body[5*32 +: 32] = {28'd0, state_now};
                            body[6*32 +: 32] = {31'd0, tx_enable};
                            body[7*32 +: 32] = {19'd0, fault_latched};
                            body[8*32 +: 32] = inhibit_reason;
                            body[9*32 +: 32] = {31'd0, muted};
                            body[10*32 +: 32] = {31'd0, ~inhibit_reason[2]};
                            body[13*32 +: 32] = uptime_s;
                            answer(MSG_STATUS_REPLY, body, 8'd56);
                        end else if (!is_order) begin
                            refuse(RESULT_NOT_READY, {15'd0, jumped});    // configuration and registers: not in the logic
                        end else if (txn_q == 32'd0) begin
                            refuse(RESULT_OUT_OF_RANGE, 16'd0);
                        end else if (txn_q == last_txn) begin
                            if (type_q == last_type && words_q == last_words)
                                answer(last_reply_type, last_reply, last_reply_bytes);
                            else
                                refuse(RESULT_TXN_CONFLICT, 16'd0);
                        end else if (RESCUE != 0 ||
                                     (!engine_enable && type_q != MSG_LEVEL_CEILING_SET_REQUEST)) begin
                            refuse(RESULT_NOT_READY, 16'd0);
                        end else if (jumped && (type_q == MSG_ENGINE_ARM_REQUEST || type_q == MSG_TX_ACTIVATE_REQUEST)) begin
                            refuse(RESULT_BAD_STATE, 16'd1);
                        end else begin
                            wait_count <= 32'd0;
                            if (type_q == MSG_ENGINE_ARM_REQUEST) begin
                                if (cause_result(causes) != RESULT_OK) begin
                                    answer_arm(cause_result(causes), 32'd0, causes);
                                end else if (w0 == 32'd0 || w1 != 32'd0 || over_ceiling) begin
                                    answer_arm(RESULT_OUT_OF_RANGE, 32'd0, causes);
                                end else if (generation == 32'd0 || gen_q != generation || arm_order || armed_state) begin
                                    answer_arm(generation == 32'd0 ? RESULT_NOT_READY :
                                               gen_q != generation ? RESULT_STALE_CONTEXT : RESULT_BAD_STATE,
                                               32'd0, causes);
                                end else begin
                                    arm_order <= 1'b1;
                                    validity_ms <= w0;
                                    phase <= ARM_WAIT;
                                end
                            end else if (type_q == MSG_TX_ACTIVATE_REQUEST) begin
                                if (cause_result(causes) == RESULT_OK && arm_live && !tx_order && w0 != 32'd0 &&
                                    w0 == arm_id) begin
                                    tx_order <= 1'b1;
                                    phase <= TX_WAIT;
                                end else begin
                                    answer_word(MSG_TX_ACTIVATE_REPLY, cause_result(causes) != RESULT_OK ?
                                                cause_result(causes) : RESULT_BAD_STATE, NO_FIELD, causes);
                                end
                            end else if (type_q == MSG_LEVEL_CEILING_SET_REQUEST) begin
                                if (w1 != 32'd0) begin
                                    answer_word(MSG_LEVEL_CEILING_SET_REPLY, RESULT_OUT_OF_RANGE, 32'd4, ceiling_stored);
                                end else begin
                                    ceiling_value <= w0;
                                    ceiling_go <= 1'b1;
                                    phase <= CEIL_WAIT;
                                end
                            end else if (type_q == MSG_LEVEL_SET_REQUEST) begin : level
                                logic [15:0] verdict;
                                if (!arm_live) verdict = RESULT_BAD_STATE;
                                else if (w2 != generation) verdict = RESULT_STALE_CONTEXT;
                                else if (w0[15:8] != 8'd0 || w3 != 32'd0 || asked_ramp < 16'd20 ||
                                         asked_ramp > 16'd10000 || !level_known || w1 > level_top)
                                    verdict = RESULT_OUT_OF_RANGE;
                                else verdict = RESULT_OK;
                                if (verdict != RESULT_OK) begin
                                    answer_word(MSG_LEVEL_SET_REPLY, verdict, NO_FIELD, 32'd0);
                                end else begin
                                    level_channel <= asked_channel;
                                    level_gain <= w1;
                                    level_ramp_ms <= asked_ramp;
                                    level_go <= 1'b1;
                                    phase <= LEVEL_WAIT;
                                end
                            end else begin
                                if (fault_latched == 13'd0) begin
                                    answer_clear(RESULT_BAD_STATE, 13'd0, state_now);
                                end else begin
                                    clear_bits <= w0;
                                    clear_event <= w1;
                                    clear_go <= 1'b1;
                                    phase <= CLEAR_WAIT;
                                end
                            end
                        end
                    end
                end
                ARM_WAIT: begin
                    wait_count <= wait_count + 32'd1;
                    if (armed_state) begin
                        arm_live <= 1'b1;
                        arm_id <= txn_q;
                        armed_ms <= 32'd0;
                        ms_count <= 32'd0;
                        answer_arm(RESULT_OK, txn_q, 32'd0);
                    end else if (wait_count >= ORDER_WAIT) begin
                        drop_arm;
                        answer_arm(cause_result(causes) != RESULT_OK ? cause_result(causes) : RESULT_NOT_READY,
                                   32'd0, causes);
                    end
                end
                TX_WAIT: begin
                    wait_count <= wait_count + 32'd1;
                    if (tx_enable) begin
                        answer_word(MSG_TX_ACTIVATE_REPLY, RESULT_OK, NO_FIELD, 32'd0);
                    end else if (wait_count >= ORDER_WAIT || !arm_live) begin
                        drop_arm;
                        answer_word(MSG_TX_ACTIVATE_REPLY,
                                    cause_result(causes) != RESULT_OK ? cause_result(causes) : RESULT_NOT_READY,
                                    NO_FIELD, causes);
                    end
                end
                CEIL_WAIT: if (ceiling_answer) begin
                    case (ceiling_result)
                        2'd0: answer_word(MSG_LEVEL_CEILING_SET_REPLY, RESULT_OK, NO_FIELD, ceiling_stored);
                        2'd1: answer_word(MSG_LEVEL_CEILING_SET_REPLY, RESULT_BAD_STATE, NO_FIELD, ceiling_stored);
                        2'd2: answer_word(MSG_LEVEL_CEILING_SET_REPLY, RESULT_TX_NOT_MUTED, NO_FIELD, ceiling_stored);
                        default: answer_word(MSG_LEVEL_CEILING_SET_REPLY, RESULT_OUT_OF_RANGE, 32'd0, ceiling_stored);
                    endcase
                end
                LEVEL_WAIT: if (level_answer) begin
                    case (level_result)
                        2'd0: answer_word(MSG_LEVEL_SET_REPLY, RESULT_OK, NO_FIELD, level_gain);
                        2'd1: answer_word(MSG_LEVEL_SET_REPLY, RESULT_NOT_READY, NO_FIELD, 32'd0);
                        default: answer_word(MSG_LEVEL_SET_REPLY, RESULT_OUT_OF_RANGE, NO_FIELD, 32'd0);
                    endcase
                end
                CLEAR_WAIT: if (clear_answer) begin : cleared
                    logic [3:0] after;
                    after = |clear_left ? STATE_FAULT : STATE_DISARMED;
                    case (clear_result)
                        2'd0: answer_clear(RESULT_OK, clear_left, after);
                        2'd1: answer_clear(clear_muted ? RESULT_BAD_STATE : RESULT_TX_NOT_MUTED, clear_left, after);
                        2'd2: answer_clear(RESULT_STALE_CONTEXT, clear_left, after);
                        default: answer_clear(RESULT_FAULT_LATCHED, clear_left, after);
                    endcase
                end
                ROOM: if (!full && !others_want && !msg_valid) begin
                    reply_seq <= sequence_next;
                    index <= 8'd0;
                    head_crc <= 32'hFFFF_FFFF;
                    frame_crc <= 32'hFFFF_FFFF;
                    phase <= BUILD;
                end
                BUILD: if (!full) begin
                    if (index < 8'd9) head_crc <= crc_word(head_crc, word);
                    frame_crc <= crc_word(frame_crc, word);
                    if (index == total_words) phase <= LENGTH;
                    else index <= index + 8'd1;
                end
                LENGTH: if (!full) phase <= RING;
                RING: if (!full) phase <= IDLE;
                default: phase <= IDLE;
            endcase

            // A new frame, taken while idle or while a reply still waits for room.
            if (msg_valid && (phase == IDLE || phase == ROOM)) begin
                if (phase == ROOM) replies_dropped <= replies_dropped + 32'd1;
                refusal_q <= msg_refusal;
                type_q <= msg_type;
                seq_q <= msg_sequence;
                txn_q <= msg_transaction;
                gen_q <= msg_generation;
                boot_q <= msg_boot;
                words_q <= msg_words;
                phase <= DECIDE;
            end
        end
    end
endmodule
