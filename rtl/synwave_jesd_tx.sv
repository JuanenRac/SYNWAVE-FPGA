// =============================================================================
// SYNWAVE - rtl/synwave_jesd_tx.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Transport and link layer of a JESD204B transmitter for one link: L = 3, M = 2, F = 4, S = 3, K = 32, N = N' = 16,
// Subclass 1, scrambling on. One clock is one frame: three I/Q samples in, four octets for each lane out (the first in bits
// 7..0) with a K flag for each. The 8b/10b coding and the serial transceivers belong to the device and are not here.
// The local multiframe clock is set by the first rising edge of SYSREF; a later edge out of place drops the link and needs a
// reset. Code group synchronisation is sent until SYNC~ goes high, then the initial lane alignment sequence from the next
// multiframe, then data. SYNC~ low for four clocks or more in data starts again; a shorter pulse is counted as an error
// report. Written from the parameters of this link; not checked against a vendor core or a converter.
module synwave_jesd_tx (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        sysref,
    input  logic        sync_n,
    input  logic        mute,
    input  logic [47:0] in_i,        // sample 0 in bits 15..0
    input  logic [47:0] in_q,
    output logic        in_ready,    // the samples of this clock are taken
    output logic [95:0] lane_data,   // lane l in bits 32l+31..32l
    output logic [11:0] lane_k,
    output logic        link_up,
    output logic        sysref_error,
    output logic [15:0] resyncs,
    output logic [15:0] error_reports
);
    localparam logic [7:0] COMMA = 8'hBC, FIRST = 8'h1C, LAST = 8'h7C, FRAME_END = 8'hFC, CONFIG = 8'h9C;

    typedef enum logic [2:0] {WAIT_SYSREF, CGS, ILAS, DATA, FAULT} state_t;
    state_t state;

    logic        sysref_seen, aligned;
    logic [4:0]  lmfc;
    logic [1:0]  multiframe;
    logic [2:0]  low_count;
    logic [44:0] scrambler;  // lane l in bits 15l+14..15l

    wire sysref_edge = sysref && !sysref_seen;

    // The configuration octets, by their place in the second multiframe (2..15): DID, BID, LID, SCR and L, F, K, M, N,
    // subclass and N', version and S, HD, two reserved and the checksum of the fields.
    function automatic logic [7:0] config_octet(input logic [3:0] place, input logic [1:0] lane);
        case (place)
            4'd4:  config_octet = {6'd0, lane};  // lane id
            4'd5:  config_octet = 8'h82;         // scrambling, L - 1
            4'd6:  config_octet = 8'h03;         // F - 1
            4'd7:  config_octet = 8'h1F;         // K - 1
            4'd8:  config_octet = 8'h01;         // M - 1
            4'd9:  config_octet = 8'h0F;         // N - 1
            4'd10: config_octet = 8'h2F;         // Subclass 1, N' - 1
            4'd11: config_octet = 8'h22;         // JESD204B, S - 1
            4'd15: config_octet = 8'd72 + {6'd0, lane};
            default: config_octet = 8'h00;
        endcase
    endfunction

    // Transport: octets of each lane, the first octet in its bits 31..24 here. Lane 0: I0 I1; lane 1: I2 Q0; lane 2: Q1 Q2.
    wire [95:0] plain = mute ? 96'd0
        : {in_q[31:16], in_q[47:32], in_i[47:32], in_q[15:0], in_i[15:0], in_i[31:16]};

    // Scrambler 1 + x^14 + x^15, most significant bit first, 32 bits per clock and lane.
    logic [95:0] scrambled;
    logic [44:0] next_scrambler;
    logic [14:0] s;
    logic        bit_out;
    integer      l, b;
    always @* begin
        for (l = 0; l < 3; l = l + 1) begin
            s = scrambler[15*l +: 15];
            for (b = 31; b >= 0; b = b - 1) begin
                bit_out = plain[32*l + b] ^ s[13] ^ s[14];
                scrambled[32*l + b] = bit_out;
                s = {s[13:0], bit_out};
            end
            next_scrambler[15*l +: 15] = s;
        end
    end

    logic [95:0] word;
    logic [11:0] flags;
    logic [7:0]  octet;
    logic        control;
    logic [6:0]  number;
    integer      lane, at;
    always @* begin
        word = 96'd0;
        flags = 12'd0;
        for (lane = 0; lane < 3; lane = lane + 1) begin
            for (at = 0; at < 4; at = at + 1) begin
                number = {lmfc, at[1:0]};  // octet of the multiframe
                octet = COMMA;
                control = 1'b1;
                if (state == ILAS) begin
                    control = 1'b0;
                    if (number == 7'd0) begin octet = FIRST; control = 1'b1; end
                    else if (number == 7'd127) begin octet = LAST; control = 1'b1; end
                    else if (multiframe == 2'd1 && number == 7'd1) begin octet = CONFIG; control = 1'b1; end
                    else if (multiframe == 2'd1 && number < 7'd16) octet = config_octet(number[3:0], lane[1:0]);
                    else octet = {multiframe[0], number};
                end else if (state == DATA) begin
                    octet = scrambled[32*lane + 31 - 8*at -: 8];
                    // With scrambling, a last octet of a frame equal to an alignment character is sent as one.
                    control = at == 3 && octet == (lmfc == 5'd31 ? LAST : FRAME_END);
                end
                word[32*lane + 8*at +: 8] = octet;
                flags[4*lane + at] = control;
            end
        end
    end

    wire sending = state == CGS || state == ILAS || state == DATA;
    assign in_ready = state == DATA;
    assign link_up = state == DATA;
    assign lane_data = sending ? word : 96'd0;
    assign lane_k = sending ? flags : 12'd0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= WAIT_SYSREF;
            sysref_seen <= 1'b1;  // a SYSREF already high is not an edge
            aligned <= 1'b0;
            lmfc <= 5'd0;
            multiframe <= 2'd0;
            low_count <= 3'd0;
            sysref_error <= 1'b0;
            resyncs <= 16'd0;
            error_reports <= 16'd0;
            scrambler <= {3{15'h7F80}};
        end else begin
            sysref_seen <= sysref;
            // The edge marks the clock that comes before multiframe clock 0.
            if (sysref_edge && !aligned) begin
                aligned <= 1'b1;
                lmfc <= 5'd0;
            end else begin
                lmfc <= lmfc + 5'd1;
            end
            case (state)
                WAIT_SYSREF: if (sysref_edge) state <= CGS;
                CGS: if (sync_n && lmfc == 5'd31) begin
                    state <= ILAS;
                    multiframe <= 2'd0;
                end
                ILAS: begin
                    if (lmfc == 5'd31) begin
                        multiframe <= multiframe + 2'd1;
                        if (multiframe == 2'd3) begin
                            state <= DATA;
                            low_count <= 3'd0;
                            scrambler <= {3{15'h7F80}};
                        end
                    end
                end
                DATA: begin
                    scrambler <= next_scrambler;
                    if (!sync_n) begin
                        low_count <= low_count + 3'd1;
                        if (low_count == 3'd3) begin
                            state <= CGS;
                            resyncs <= resyncs + 16'd1;
                        end
                    end else begin
                        if (low_count != 3'd0) error_reports <= error_reports + 16'd1;
                        low_count <= 3'd0;
                    end
                end
                default: ;
            endcase
            if (sysref_edge && aligned && lmfc != 5'd31) begin
                state <= FAULT;
                sysref_error <= 1'b1;
            end
        end
    end
endmodule
