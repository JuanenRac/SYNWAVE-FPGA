// =============================================================================
// SYNWAVE - rtl/synwave_dab_eti.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// ETI(NI) demultiplexer (ETSI ETS 300 799) in front of synwave_dab_encoder, transmission mode I. It takes the bytes of the
// 6144-byte frames, finds them by their synchronisation word and drives the commands of the encoder: open the CIF, the FIC,
// every sub-channel, close it.
//
// A frame is used only when its whole content has been checked: both CRCs, the lengths, mode I and a FIC. A wrong header is
// left at once and the search starts again. Frames are placed by their frame phase (FP), so that the four CIFs of a
// transmission frame are the ones of a multiplexer. Once a first frame has been used, a frame that is wrong or missing is
// replaced by an empty CIF (zero FIC, no sub-channels: a receiver rejects its FIBs), which keeps the time of the multiplex.
// Before that, frames that do not start a transmission frame are dropped.
// There is one buffer: no byte is taken while a frame is handed to the encoder.
// Sub-channels with a protection the standard does not have, or a length that does not agree with it, are given to the
// encoder, which rejects them; their bytes are skipped. The short form of the protection (unequal) is read as a reserved 1,
// the table switch 0 and the level. The time stamp (TIST), ERR and MNSC are not used.
module synwave_dab_eti (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [7:0]  in_byte,
    output logic        cmd_valid,
    input  logic        cmd_ready,
    output logic [1:0]  cmd_op,
    output logic [1:0]  cmd_kind,
    output logic [2:0]  cmd_level,
    output logic [7:0]  cmd_n,
    output logic [9:0]  cmd_sad,
    input  logic [15:0] rejected,       // of the encoder: a command that moves it took no bytes
    output logic        data_valid,
    input  logic        data_ready,
    output logic [7:0]  data_byte,
    output logic        aligned,        // a first frame has been used
    output logic [15:0] frames_used,
    output logic [15:0] frames_bad,     // wrong header, CRC, length or mode
    output logic [15:0] frames_dropped, // good but before the first transmission frame
    output logic [15:0] cifs_padded     // empty CIFs sent in place of wrong or missing frames
);
    localparam logic [12:0] FRAME_LAST = 13'd6143;
    localparam logic [1:0] OP_FIC = 2'd0, OP_OPEN = 2'd1, OP_SUB = 2'd2, OP_CLOSE = 2'd3;

    typedef enum logic [3:0] {
        RECEIVE, PLACE, OPEN, FIC, FIC_READ, FIC_GIVE, ENTRY, SUB, CHECK, DATA_READ, DATA_GIVE, CLOSE
    } state_t;
    state_t state;

    function automatic logic [15:0] crc_step(input logic [15:0] crc, input logic [7:0] data);
        logic [15:0] r;
        integer b;
        r = crc ^ {data, 8'h00};
        for (b = 0; b < 8; b = b + 1) r = r[15] ? {r[14:0], 1'b0} ^ 16'h1021 : {r[14:0], 1'b0};
        crc_step = r;
    endfunction

    logic [7:0]  memory [0:6143];
    logic [12:0] at;             // byte of the frame being received
    logic [23:0] window;         // the last three bytes, for the search
    logic        found;          // the synchronisation word has been seen
    logic [6:0]  streams;
    logic [2:0]  phase;          // FP of the frame
    logic [1:0]  mode_id;
    logic        has_fic;
    logic [10:0] words;          // FL
    logic [19:0] stream_bytes;   // sum of STL * 8
    logic [1:0]  stl_high;
    logic [15:0] crc;
    logic [7:0]  crc_high;
    logic        header_good, data_good;

    wire [12:0] header_end = 13'd8 + {4'd0, streams, 2'd0};  // first byte of MNSC
    wire [19:0] main_bytes = stream_bytes + 20'd96;
    wire [19:0] main_start = {7'd0, header_end} + 20'd4;
    wire [19:0] main_end = main_start + main_bytes;          // first byte of the end of frame

    wire sync_seen = {window[15:0], in_byte} == 24'h073AB6 || {window[15:0], in_byte} == 24'hF8C549;
    wire length_good = has_fic && mode_id == 2'd1 && streams <= 7'd64
                     && {9'd0, words} == {13'd0, streams} + 20'd1 + (main_bytes >> 2) && main_end + 20'd8 <= 20'd6144;

    assign in_ready = state == RECEIVE;
    wire take = in_valid && in_ready;

    // The read side.
    logic [12:0] read_address;
    logic [7:0]  read_byte;
    always_ff @(posedge clk) begin
        if (take) memory[at] <= in_byte;
        read_byte <= memory[read_address];
    end

    logic        good;           // of the received frame
    logic        padding;        // the CIF being sent is empty
    logic [1:0]  cifs;           // CIFs sent, modulo 4
    logic [6:0]  entry;          // sub-channel being sent
    logic [2:0]  step;           // of the read of its four STC bytes
    logic [31:0] stc;
    logic [12:0] data_at, left;
    logic [15:0] rejected_before;

    wire [9:0]  sad = stc[25:16];
    wire [5:0]  tpl = stc[15:10];
    wire [9:0]  stl = stc[9:0];
    wire [12:0] length = {stl, 3'd0};
    // STL / 3 and STL / 12, exact for every value of STL.
    wire [19:0] third = {10'd0, stl} * 20'd683;
    wire [8:0]  n_a = third[19:11];
    wire [6:0]  n_b = third[19:13];
    wire set_a = tpl[5] && tpl[4:2] == 3'd0 && {1'b0, n_a} * 10'd3 == stl && n_a <= 9'd216;
    wire set_b = tpl[5] && tpl[4:2] == 3'd1 && {3'd0, n_b} * 10'd12 == stl;

    assign cmd_valid = state == OPEN || state == FIC || state == SUB || state == CLOSE;
    assign cmd_op = state == OPEN ? OP_OPEN : state == FIC ? OP_FIC : state == SUB ? OP_SUB : OP_CLOSE;
    wire unequal = tpl[5:3] == 3'b010 && {1'b0, n_a} * 10'd3 == stl && n_a <= 9'd216;
    assign cmd_kind = set_a ? 2'd1 : set_b ? 2'd2 : 2'd3;
    assign cmd_level = tpl[5] ? {1'b0, tpl[1:0]} : tpl[2:0];
    assign cmd_n = set_a || unequal ? n_a[7:0] : set_b ? {1'b0, n_b} : 8'd0;
    assign cmd_sad = sad;
    assign data_valid = state == FIC_GIVE || state == DATA_GIVE;
    assign data_byte = state == FIC_GIVE && padding ? 8'd0 : read_byte;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= RECEIVE;
            at <= 13'd0;
            window <= 24'd0;
            found <= 1'b0;
            streams <= 7'd0;
            phase <= 3'd0;
            mode_id <= 2'd0;
            has_fic <= 1'b0;
            words <= 11'd0;
            stream_bytes <= 20'd0;
            stl_high <= 2'd0;
            crc <= 16'hFFFF;
            crc_high <= 8'd0;
            header_good <= 1'b0;
            data_good <= 1'b0;
            read_address <= 13'd0;
            good <= 1'b0;
            padding <= 1'b0;
            cifs <= 2'd0;
            entry <= 7'd0;
            step <= 3'd0;
            stc <= 32'd0;
            data_at <= 13'd0;
            left <= 13'd0;
            rejected_before <= 16'd0;
            aligned <= 1'b0;
            frames_used <= 16'd0;
            frames_bad <= 16'd0;
            frames_dropped <= 16'd0;
            cifs_padded <= 16'd0;
        end else begin
            case (state)
                RECEIVE: if (take) begin
                    window <= {window[15:0], in_byte};
                    if (!found) begin
                        // Search: byte 0 is ERR, 1 to 3 the synchronisation word. Until it is seen the last byte taken
                        // is kept as byte 0 (`at` stays at 0).
                        if (sync_seen) begin
                            found <= 1'b1;
                            at <= 13'd4;
                            crc <= 16'hFFFF;
                            stream_bytes <= 20'd0;
                            streams <= 7'd0;
                            header_good <= 1'b0;
                            data_good <= 1'b0;
                        end
                    end else begin
                        at <= at + 13'd1;
                        if (at == 13'd5) begin
                            has_fic <= in_byte[7];
                            streams <= in_byte[6:0];
                        end
                        if (at == 13'd6) begin
                            phase <= in_byte[7:5];
                            mode_id <= in_byte[4:3];
                            words[10:8] <= in_byte[2:0];
                        end
                        if (at == 13'd7) words[7:0] <= in_byte;
                        if (at >= 13'd8 && at < header_end) begin
                            if (at[1:0] == 2'd2) stl_high <= in_byte[1:0];
                            if (at[1:0] == 2'd3) stream_bytes <= stream_bytes + {7'd0, stl_high, in_byte, 3'd0};
                        end
                        if (at == 13'd5 && in_byte[6:0] > 7'd64) begin  // not a frame: search again
                            found <= 1'b0;
                            at <= 13'd0;
                            frames_bad <= frames_bad + 16'd1;
                            good <= 1'b0;
                            state <= PLACE;
                        end
                        // Header CRC, over FCT to MNSC.
                        if (at >= 13'd4 && at < header_end + 13'd2) crc <= crc_step(crc, in_byte);
                        if (at >= 13'd8 && at == header_end + 13'd2) crc_high <= in_byte;
                        if (at >= 13'd8 && at == header_end + 13'd3) begin
                            if ({crc_high, in_byte} == ~crc && length_good) begin
                                header_good <= 1'b1;
                                crc <= 16'hFFFF;
                            end else begin
                                found <= 1'b0;
                                at <= 13'd0;
                                frames_bad <= frames_bad + 16'd1;
                                good <= 1'b0;
                                state <= PLACE;
                            end
                        end
                        // Main stream CRC.
                        if (header_good) begin
                            if ({7'd0, at} >= main_start && {7'd0, at} < main_end) crc <= crc_step(crc, in_byte);
                            if ({7'd0, at} == main_end) crc_high <= in_byte;
                            if ({7'd0, at} == main_end + 20'd1) data_good <= {crc_high, in_byte} == ~crc;
                        end
                        if (at == FRAME_LAST) begin
                            found <= 1'b0;
                            at <= 13'd0;
                            good <= data_good;
                            if (!data_good) frames_bad <= frames_bad + 16'd1;
                            state <= PLACE;
                        end
                    end
                end
                PLACE: begin  // where the received frame goes
                    padding <= 1'b0;
                    if (good && phase[1:0] == cifs) begin
                        state <= OPEN;
                        aligned <= 1'b1;
                        frames_used <= frames_used + 16'd1;
                    end else if (aligned) begin
                        // A wrong frame takes one empty CIF; a good one is preceded by as many as are missing.
                        padding <= 1'b1;
                        cifs_padded <= cifs_padded + 16'd1;
                        state <= OPEN;
                    end else begin
                        if (good) frames_dropped <= frames_dropped + 16'd1;
                        state <= RECEIVE;
                    end
                end
                OPEN: if (cmd_ready) state <= FIC;
                FIC: if (cmd_ready) begin
                    read_address <= main_start[12:0];
                    left <= 13'd96;
                    state <= FIC_READ;
                end
                FIC_READ: state <= FIC_GIVE;
                FIC_GIVE: if (data_ready) begin
                    read_address <= read_address + 13'd1;
                    left <= left - 13'd1;
                    state <= FIC_READ;
                    if (left == 13'd1) begin
                        data_at <= main_start[12:0] + 13'd96;
                        entry <= 7'd0;
                        step <= 3'd0;
                        read_address <= 13'd8;
                        state <= padding || streams == 7'd0 ? CLOSE : ENTRY;
                    end
                end
                ENTRY: begin  // four bytes of STC
                    if (step != 3'd0) stc <= {stc[23:0], read_byte};
                    if (step < 3'd3) read_address <= read_address + 13'd1;
                    step <= step + 3'd1;
                    if (step == 3'd4) state <= SUB;
                end
                SUB: if (cmd_ready) begin
                    rejected_before <= rejected;
                    state <= CHECK;
                end
                CHECK: begin
                    if (rejected == rejected_before) begin
                        read_address <= data_at;
                        left <= length;
                        state <= DATA_READ;
                    end else begin
                        left <= 13'd0;
                        state <= DATA_READ;
                    end
                end
                DATA_READ: if (left != 13'd0) begin
                    state <= DATA_GIVE;
                end else begin  // the sub-channel is done or was rejected
                    data_at <= data_at + length;
                    entry <= entry + 7'd1;
                    step <= 3'd0;
                    read_address <= 13'd8 + {4'd0, entry + 7'd1, 2'd0};
                    state <= entry + 7'd1 == streams ? CLOSE : ENTRY;
                end
                DATA_GIVE: if (data_ready) begin
                    read_address <= read_address + 13'd1;
                    left <= left - 13'd1;
                    state <= DATA_READ;
                end
                CLOSE: if (cmd_ready) begin
                    cifs <= cifs + 2'd1;
                    // A good frame that came after missing ones waits for its place.
                    state <= padding && good ? PLACE : RECEIVE;
                end
                default: state <= RECEIVE;
            endcase
        end
    end
endmodule
