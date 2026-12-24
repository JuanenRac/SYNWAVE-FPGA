// =============================================================================
// SYNWAVE - rtl/synwave_dab_encoder.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// From the bytes of four CIFs to the bit pairs of one DAB mode I transmission frame (ETSI EN 300 401): channel coding, time
// interleaving of the sub-channels and assembly of the FIC and MSC symbols. PRBS goes in the unused capacity units.
//
// Commands, one at a time: 1 opens a CIF (fills it with the padding), 2 adds a sub-channel to the open CIF, 0 gives the FIC of
// the open CIF, 3 closes it. Commands 0 and 2 are followed by their bytes. A command that cannot be done (wrong order,
// protection not admitted, a sub-channel outside the CIF or over another one, closing a CIF without its FIC) is counted in
// `rejected` and takes no bytes. After the fourth CIF, `frame_ready` is high until the first pair is taken, and no command is
// accepted until the 75 x 1536 pairs have left. There is one buffer: it does not receive while it sends.
// Not here: the CRC of the input frames, their time, the TII and the sub-channel tables of the FIC.
module synwave_dab_encoder (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear,         // start the time interleaving again
    input  logic        cmd_valid,
    output logic        cmd_ready,
    input  logic [1:0]  cmd_op,
    input  logic [1:0]  cmd_kind,      // of a sub-channel: 1 set A, 2 set B, 3 unequal
    input  logic [2:0]  cmd_level,
    input  logic [7:0]  cmd_n,
    input  logic [9:0]  cmd_sad,       // start address in capacity units
    output logic [15:0] rejected,
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [7:0]  in_byte,
    output logic        frame_ready,
    output logic        dout_valid,
    input  logic        dout_ready,
    output logic [1:0]  dout
);
    localparam logic [17:0] CIF_BITS = 18'd55296;
    localparam logic [17:0] MSC_BASE = 18'd9216;
    localparam logic [1:0] OP_FIC = 2'd0, OP_OPEN = 2'd1, OP_SUB = 2'd2, OP_CLOSE = 2'd3;

    typedef enum logic [2:0] {IDLE, PADDING, CODE, DRAIN, READ_LOW, READ_HIGH, SEND} state_t;
    state_t state;

    logic         frame_mem [0:230399];  // four FIC codewords, then four CIFs
    logic         open, have_fic, fic_word;
    logic [1:0]   cif;
    logic [863:0] used;                   // capacity units of the open CIF
    logic [15:0]  position;               // PRBS position or coded bit
    logic [15:0]  base_address;
    logic [8:0]   padding_prbs;
    logic [6:0]   symbol;
    logic [10:0]  pair;
    logic         low_bit, high_bit;

    logic        supported;
    logic [11:0] l1, l2, l3, l4;
    logic [4:0]  pi1, pi2, pi3, pi4;
    logic [3:0]  zeros;
    logic [16:0] output_bits;
    synwave_dab_profile profile (
        .kind(cmd_op == OP_FIC ? 2'd0 : cmd_kind), .level(cmd_level), .n(cmd_n), .supported(supported), .l1(l1), .l2(l2),
        .l3(l3), .l4(l4), .pi1(pi1), .pi2(pi2), .pi3(pi3), .pi4(pi4), .padding(zeros), .output_bits(output_bits)
    );

    wire [10:0]  units = {1'b0, output_bits[15:6]};
    wire [10:0]  end_unit = {1'b0, cmd_sad} + units;
    wire [863:0] mask = ~({864{1'b1}} << units) << cmd_sad;
    wire sub_ok = open && supported && cmd_kind != 2'd0 && end_unit <= 11'd864 && (used & mask) == 864'd0;
    wire command_ok = cmd_op == OP_OPEN ? !open
                    : cmd_op == OP_FIC ? open
                    : cmd_op == OP_SUB ? sub_ok
                    : open && have_fic;

    assign cmd_ready = state == IDLE && !frame_ready;
    wire command = cmd_valid && cmd_ready;
    wire start_code = command && command_ok && (cmd_op == OP_FIC || cmd_op == OP_SUB);

    logic coder_busy, coded_valid, coded_ready, coded_bit, coded_last;
    synwave_dab_coder coder (
        .clk(clk), .rst_n(rst_n), .start(start_code), .l1(l1), .l2(l2), .l3(l3), .l4(l4), .pi1(pi1), .pi2(pi2),
        .pi3(pi3), .pi4(pi4), .padding(zeros), .busy(coder_busy),
        .in_valid(in_valid), .in_ready(in_ready), .in_byte(in_byte), .out_valid(coded_valid), .out_ready(coded_ready),
        .out_bit(coded_bit), .out_last(coded_last)
    );

    logic        turned_ready, turned_valid, turned_bit;
    logic [15:0] turned_addr;
    wire next_cif = command && command_ok && cmd_op == OP_CLOSE;
    synwave_dab_interleaver interleaver (
        .clk(clk), .rst_n(rst_n), .clear(clear), .next_cif(next_cif), .in_valid(coded_valid && !fic_word),
        .in_ready(turned_ready), .in_addr(base_address + position), .in_bit(coded_bit), .out_valid(turned_valid),
        .out_ready(1'b1), .out_addr(turned_addr), .out_bit(turned_bit)
    );
    assign coded_ready = fic_word ? 1'b1 : turned_ready;

    wire [17:0] cif_base = MSC_BASE + {16'd0, cif} * CIF_BITS;
    wire [17:0] fic_address = {16'd0, cif} * 18'd2304 + {2'd0, position};
    wire [17:0] low_address = {11'd0, symbol} * 18'd3072 + {7'd0, pair};
    wire padding_bit = padding_prbs[8] ^ padding_prbs[4];

    assign dout_valid = state == SEND;
    assign dout = {high_bit, low_bit};

    // One write port and one read port.
    logic        write_enable, write_bit;
    logic [17:0] write_address;
    always @* begin
        write_enable = 1'b0;
        write_bit = 1'b0;
        write_address = 18'd0;
        if (state == PADDING) begin
            write_enable = 1'b1;
            write_bit = padding_bit;
            write_address = cif_base + {2'd0, position};
        end else if (turned_valid) begin
            write_enable = 1'b1;
            write_bit = turned_bit;
            write_address = cif_base + {2'd0, turned_addr};
        end else if (coded_valid && fic_word) begin
            write_enable = 1'b1;
            write_bit = coded_bit;
            write_address = fic_address;
        end
    end

    always_ff @(posedge clk) begin
        if (write_enable) frame_mem[write_address] <= write_bit;
        if (state == READ_LOW) low_bit <= frame_mem[low_address];
        if (state == READ_HIGH) high_bit <= frame_mem[low_address + 18'd1536];
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            open <= 1'b0;
            have_fic <= 1'b0;
            fic_word <= 1'b0;
            cif <= 2'd0;
            used <= 864'd0;
            position <= 16'd0;
            base_address <= 16'd0;
            padding_prbs <= 9'h1FF;
            symbol <= 7'd0;
            pair <= 11'd0;
            rejected <= 16'd0;
            frame_ready <= 1'b0;
        end else begin
            if (command && !command_ok) rejected <= rejected + 16'd1;
            case (state)
                IDLE: if (command && command_ok) begin
                    position <= 16'd0;
                    case (cmd_op)
                        OP_OPEN: begin
                            state <= PADDING;
                            open <= 1'b1;
                            have_fic <= 1'b0;
                            used <= 864'd0;
                            padding_prbs <= 9'h1FF;
                        end
                        OP_FIC: begin
                            state <= CODE;
                            fic_word <= 1'b1;
                            have_fic <= 1'b1;
                        end
                        OP_SUB: begin
                            state <= CODE;
                            fic_word <= 1'b0;
                            used <= used | mask;
                            base_address <= {cmd_sad, 6'd0};
                        end
                        default: begin  // close
                            open <= 1'b0;
                            cif <= cif + 2'd1;
                            if (cif == 2'd3) begin
                                frame_ready <= 1'b1;
                                state <= READ_LOW;
                                symbol <= 7'd0;
                                pair <= 11'd0;
                            end
                        end
                    endcase
                end
                PADDING: begin
                    padding_prbs <= {padding_prbs[7:0], padding_bit};
                    position <= position + 16'd1;
                    if (position == CIF_BITS[15:0] - 16'd1) state <= IDLE;
                end
                CODE: if (coded_valid && coded_ready) begin
                    position <= position + 16'd1;
                    if (coded_last) state <= DRAIN;
                end
                DRAIN: state <= IDLE;  // the last bit leaves the interleaver
                READ_LOW: state <= READ_HIGH;
                READ_HIGH: state <= SEND;
                SEND: if (dout_ready) begin
                    frame_ready <= 1'b0;
                    state <= READ_LOW;
                    pair <= pair + 11'd1;
                    if (pair == 11'd1535) begin
                        pair <= 11'd0;
                        symbol <= symbol + 7'd1;
                        if (symbol == 7'd74) state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
