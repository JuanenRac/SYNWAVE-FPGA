// =============================================================================
// SYNWAVE - rtl/synwave_dab_interleaver.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Time interleaving of DAB (ETSI EN 300 401, clause 12, table 21) by position in the CIF: the bit written at address a comes
// out d(a mod 16) CIFs later. A sub-channel starts on a multiple of 64 bits, so a mod 16 is its place in the codeword.
// The last 16 CIFs are kept in one memory (in a device it would be external memory); older CIFs than there are count as
// zeros. `next_cif` closes a CIF, `clear` starts again. A sub-channel that moves loses its history.
module synwave_dab_interleaver (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear,
    input  logic        next_cif,
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [15:0] in_addr,
    input  logic        in_bit,
    output logic        out_valid,
    input  logic        out_ready,
    output logic [15:0] out_addr,
    output logic        out_bit
);
    logic memory [0:(1 << 20) - 1];  // {CIF slot, address}
    logic [3:0] slot, filled, delay;

    always @* begin
        case (in_addr[3:0])
            4'd0: delay = 4'd0;
            4'd1: delay = 4'd8;
            4'd2: delay = 4'd4;
            4'd3: delay = 4'd12;
            4'd4: delay = 4'd2;
            4'd5: delay = 4'd10;
            4'd6: delay = 4'd6;
            4'd7: delay = 4'd14;
            4'd8: delay = 4'd1;
            4'd9: delay = 4'd9;
            4'd10: delay = 4'd5;
            4'd11: delay = 4'd13;
            4'd12: delay = 4'd3;
            4'd13: delay = 4'd11;
            4'd14: delay = 4'd7;
            default: delay = 4'd15;
        endcase
    end

    wire [3:0] old_slot = slot - delay;
    wire take = in_valid && in_ready;
    assign in_ready = !out_valid || out_ready;

    logic       read_bit, held_bit, use_zero, use_held;
    assign out_bit = use_zero ? 1'b0 : use_held ? held_bit : read_bit;

    always_ff @(posedge clk) begin
        if (take) begin
            memory[{slot, in_addr}] <= in_bit;
            read_bit <= memory[{old_slot, in_addr}];
            held_bit <= in_bit;
            use_held <= delay == 4'd0;
            use_zero <= delay > filled;
            out_addr <= in_addr;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_valid <= 1'b0;
            slot <= 4'd0;
            filled <= 4'd0;
        end else begin
            if (take) out_valid <= 1'b1;
            else if (out_ready) out_valid <= 1'b0;
            if (clear) begin
                filled <= 4'd0;
            end else if (next_cif) begin
                slot <= slot + 4'd1;
                if (filled != 4'd15) filled <= filled + 4'd1;
            end
        end
    end
endmodule
