// =============================================================================
// SYNWAVE - rtl/synwave_dab_coder.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Channel coding of one codeword of DAB (ETSI EN 300 401): energy dispersal (clause 10), the convolutional code of memory 6
// with generators 133, 171, 145 and 133 octal, its puncturing (clause 11) and the padding bits of unequal protection. One bit
// per clock.
// `start` takes the profile (see synwave_dab_profile); the block then asks for (l1 + l2 + l3 + l4) * 4 bytes, most significant bit
// first. `start` while busy is ignored.
module synwave_dab_coder (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start,
    input  logic [11:0] l1,
    input  logic [11:0] l2,
    input  logic [11:0] l3,
    input  logic [11:0] l4,
    input  logic [4:0]  pi1,
    input  logic [4:0]  pi2,
    input  logic [4:0]  pi3,
    input  logic [4:0]  pi4,
    input  logic [3:0]  padding,
    output logic        busy,
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [7:0]  in_byte,
    output logic        out_valid,
    input  logic        out_ready,
    output logic        out_bit,
    output logic        out_last
);
    typedef enum logic [1:0] {IDLE, FETCH, EMIT, PAD} state_t;
    state_t state;

    logic [11:0] first_end, second_end, third_end;  // blocks before the second, third and fourth parts
    logic [4:0]  first_pi, second_pi, third_pi, fourth_pi;
    logic [3:0]  zeros_left;
    logic [13:0] bytes_left;
    logic [16:0] in_count;     // data bits taken into the code
    logic [7:0]  shift;        // bits of the byte still to take, the next one in bit 7
    logic [2:0]  bit_index;
    logic        tail;
    logic [2:0]  tail_count;
    logic [8:0]  dispersal;    // bit 0 is stage 1
    logic [6:0]  window;       // bit 6 is the input bit
    logic [1:0]  mother;       // which of the four mother bits

    wire dispersal_bit = dispersal[8] ^ dispersal[4];
    // Puncturing vectors of table 13 as a rule: every group of four keeps its first bit, PI/8 more of each group, and one
    // more in the PI mod 8 groups that come first in bit-reversed order. The tail keeps two of four.
    wire [11:0] block = in_count[16:5];
    wire [4:0] pi = block < first_end ? first_pi : block < second_end ? second_pi : block < third_end ? third_pi : fourth_pi;
    wire [11:0] blocks = l1 + l2 + l3 + l4;
    wire [2:0] rank = {bit_index[0], bit_index[1], bit_index[2]};
    wire [2:0] extra = {1'b0, pi[4:3]} + {2'd0, rank < pi[2:0]};
    wire [2:0] last_mother = tail ? 3'd1 : extra;

    assign busy = state != IDLE;
    assign in_ready = state == FETCH;
    assign out_valid = state == EMIT || state == PAD;
    assign out_bit = state == PAD ? 1'b0 : mother == 2'd0 ? ^(window & 7'o133) : mother == 2'd1 ? ^(window & 7'o171)
                   : mother == 2'd2 ? ^(window & 7'o145) : ^(window & 7'o133);
    assign out_last = state == PAD ? zeros_left == 4'd1
                    : state == EMIT && tail && tail_count == 3'd5 && {1'b0, mother} == last_mother && zeros_left == 4'd0;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            first_end <= 12'd0;
            second_end <= 12'd0;
            third_end <= 12'd0;
            first_pi <= 5'd0;
            second_pi <= 5'd0;
            third_pi <= 5'd0;
            fourth_pi <= 5'd0;
            zeros_left <= 4'd0;
            bytes_left <= 14'd0;
            in_count <= 17'd0;
            shift <= 8'd0;
            bit_index <= 3'd0;
            tail <= 1'b0;
            tail_count <= 3'd0;
            dispersal <= 9'h1FF;
            window <= 7'd0;
            mother <= 2'd0;
        end else begin
            case (state)
                IDLE: if (start && blocks != 12'd0) begin
                    state <= FETCH;
                    first_end <= l1;
                    second_end <= l1 + l2;
                    third_end <= l1 + l2 + l3;
                    first_pi <= pi1;
                    second_pi <= pi2;
                    third_pi <= pi3;
                    fourth_pi <= pi4;
                    zeros_left <= padding;
                    bytes_left <= {blocks, 2'd0};
                    in_count <= 17'd0;
                    tail <= 1'b0;
                    tail_count <= 3'd0;
                    dispersal <= 9'h1FF;
                    window <= 7'd0;
                end
                FETCH: if (in_valid) begin
                    state <= EMIT;
                    bytes_left <= bytes_left - 14'd1;
                    window <= {in_byte[7] ^ dispersal_bit, window[6:1]};
                    dispersal <= {dispersal[7:0], dispersal_bit};
                    shift <= {in_byte[6:0], 1'b0};
                    bit_index <= 3'd0;
                    mother <= 2'd0;
                end
                EMIT: if (out_ready) begin
                    if ({1'b0, mother} != last_mother) begin
                        mother <= mother + 2'd1;
                    end else begin
                        mother <= 2'd0;
                        if (tail) begin
                            window <= {1'b0, window[6:1]};
                            tail_count <= tail_count + 3'd1;
                            if (tail_count == 3'd5) state <= zeros_left == 4'd0 ? IDLE : PAD;
                        end else begin
                            in_count <= in_count + 17'd1;
                            if (bit_index != 3'd7) begin
                                window <= {shift[7] ^ dispersal_bit, window[6:1]};
                                dispersal <= {dispersal[7:0], dispersal_bit};
                                shift <= {shift[6:0], 1'b0};
                                bit_index <= bit_index + 3'd1;
                            end else if (bytes_left != 14'd0) begin
                                state <= FETCH;
                            end else begin
                                tail <= 1'b1;
                                window <= {1'b0, window[6:1]};
                            end
                        end
                    end
                end
                PAD: if (out_ready) begin
                    zeros_left <= zeros_left - 4'd1;
                    if (zeros_left == 4'd1) state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
