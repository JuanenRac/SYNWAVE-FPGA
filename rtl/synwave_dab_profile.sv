// =============================================================================
// SYNWAVE - rtl/synwave_dab_profile.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The puncturing profile of a DAB codeword (ETSI EN 300 401, clause 11): the FIC of one CIF, the equal error protection of
// sets A and B and the unequal protection of DAB audio (synwave_dab_uep). `supported` stays low for a bit rate or level that
// does not exist or does not fit in a CIF. Combinational.
module synwave_dab_profile (
    input  logic [1:0]  kind,         // 0 FIC, 1 set A, 2 set B, 3 unequal protection
    input  logic [2:0]  level,        // 0..3 for levels 1 to 4; 0..4 for levels 1 to 5 of unequal protection
    input  logic [7:0]  n,            // bit rate / 8 kbit/s (set A, unequal) or / 32 kbit/s (set B)
    output logic        supported,
    output logic [11:0] l1,           // blocks of 128 mother bits punctured with pi1
    output logic [11:0] l2,
    output logic [11:0] l3,           // l3, l4 and padding: unequal protection only
    output logic [11:0] l4,
    output logic [4:0]  pi1,
    output logic [4:0]  pi2,
    output logic [4:0]  pi3,
    output logic [4:0]  pi4,
    output logic [3:0]  padding,      // zero bits after the codeword
    output logic [16:0] output_bits   // punctured bits, tail and padding included
);
    logic        exists;
    logic [11:0] a1, a2, a3, a4;
    logic [4:0]  b1, b2, b3, b4;
    logic [3:0]  zeros;
    logic [19:0] length;
    wire [11:0] wide = {4'd0, n};

    logic        unequal;
    logic [47:0] unequal_blocks;
    logic [19:0] unequal_pi;
    logic [3:0]  unequal_padding;
    synwave_dab_uep uep (
        .level(level), .n(n), .exists(unequal), .blocks(unequal_blocks), .pi(unequal_pi), .padding(unequal_padding)
    );

    always @* begin
        exists = 1'b0;
        a1 = 12'd0;
        a2 = 12'd0;
        a3 = 12'd0;
        a4 = 12'd0;
        b1 = 5'd0;
        b2 = 5'd0;
        b3 = 5'd0;
        b4 = 5'd0;
        zeros = 4'd0;
        if (kind == 2'd0) begin
            exists = 1'b1;
            a1 = 12'd21;
            a2 = 12'd3;
            b1 = 5'd16;
            b2 = 5'd15;
        end else if (kind == 2'd1 && !level[2] && n >= 8'd1 && n <= 8'd216) begin
            exists = 1'b1;
            case (level[1:0])
                2'd0: begin a1 = 12'd6 * wide - 12'd3; a2 = 12'd3; b1 = 5'd24; b2 = 5'd23; end
                2'd1: if (n == 8'd1) begin a1 = 12'd5; a2 = 12'd1; b1 = 5'd13; b2 = 5'd12; end
                      else begin a1 = 12'd2 * wide - 12'd3; a2 = 12'd4 * wide + 12'd3; b1 = 5'd14; b2 = 5'd13; end
                2'd2: begin a1 = 12'd6 * wide - 12'd3; a2 = 12'd3; b1 = 5'd8; b2 = 5'd7; end
                default: begin a1 = 12'd4 * wide - 12'd3; a2 = 12'd2 * wide + 12'd3; b1 = 5'd3; b2 = 5'd2; end
            endcase
        end else if (kind == 2'd2 && !level[2] && n >= 8'd1 && n <= 8'd57) begin
            exists = 1'b1;
            a1 = 12'd24 * wide - 12'd3;
            a2 = 12'd3;
            case (level[1:0])
                2'd0: b1 = 5'd10;
                2'd1: b1 = 5'd6;
                2'd2: b1 = 5'd4;
                default: b1 = 5'd2;
            endcase
            b2 = b1 - 5'd1;
        end else if (kind == 2'd3 && unequal) begin
            exists = 1'b1;
            {a1, a2, a3, a4} = unequal_blocks;
            {b1, b2, b3, b4} = unequal_pi;
            zeros = unequal_padding;
        end
    end

    always @* begin
        length = {8'd0, a1} * (20'd32 + {13'd0, b1, 2'd0}) + {8'd0, a2} * (20'd32 + {13'd0, b2, 2'd0})
               + {8'd0, a3} * (20'd32 + {13'd0, b3, 2'd0}) + {8'd0, a4} * (20'd32 + {13'd0, b4, 2'd0})
               + 20'd12 + {16'd0, zeros};
        supported = exists && length <= 20'd55296;
        l1 = supported ? a1 : 12'd0;
        l2 = supported ? a2 : 12'd0;
        l3 = supported ? a3 : 12'd0;
        l4 = supported ? a4 : 12'd0;
        pi1 = supported ? b1 : 5'd0;
        pi2 = supported ? b2 : 5'd0;
        pi3 = supported ? b3 : 5'd0;
        pi4 = supported ? b4 : 5'd0;
        padding = supported ? zeros : 4'd0;
        output_bits = supported ? length[16:0] : 17'd0;
    end
endmodule
