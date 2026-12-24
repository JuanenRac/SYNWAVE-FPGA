// =============================================================================
// SYNWAVE - rtl/synwave_dab_uep.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The profiles of unequal error protection (ETSI EN 300 401, tables 8 and 15) by bit rate and level. Written by
// tb/model/write_tables.py from tb/model/dab_uep.py. Combinational.
module synwave_dab_uep (
    input  logic [2:0]  level,      // 0..4 for levels 1 to 5
    input  logic [7:0]  n,          // bit rate / 8 kbit/s
    output logic        exists,
    output logic [47:0] blocks,     // {L1, L2, L3, L4}
    output logic [19:0] pi,         // {PI1, PI2, PI3, PI4}
    output logic [3:0]  padding
);
    always @* begin
        exists = 1'b1;
        case ({level, n})
            {3'd4, 8'd4}: begin blocks = {12'd3, 12'd4, 12'd17, 12'd0};
                pi = {5'd5, 5'd3, 5'd2, 5'd0}; padding = 4'd0; end
            {3'd3, 8'd4}: begin blocks = {12'd3, 12'd3, 12'd18, 12'd0};
                pi = {5'd11, 5'd6, 5'd5, 5'd0}; padding = 4'd0; end
            {3'd2, 8'd4}: begin blocks = {12'd3, 12'd4, 12'd14, 12'd3};
                pi = {5'd15, 5'd9, 5'd6, 5'd8}; padding = 4'd0; end
            {3'd1, 8'd4}: begin blocks = {12'd3, 12'd4, 12'd14, 12'd3};
                pi = {5'd22, 5'd13, 5'd8, 5'd13}; padding = 4'd0; end
            {3'd0, 8'd4}: begin blocks = {12'd3, 12'd5, 12'd13, 12'd3};
                pi = {5'd24, 5'd17, 5'd12, 5'd17}; padding = 4'd4; end
            {3'd4, 8'd6}: begin blocks = {12'd4, 12'd3, 12'd26, 12'd3};
                pi = {5'd5, 5'd4, 5'd2, 5'd3}; padding = 4'd0; end
            {3'd3, 8'd6}: begin blocks = {12'd3, 12'd4, 12'd26, 12'd3};
                pi = {5'd9, 5'd6, 5'd4, 5'd6}; padding = 4'd0; end
            {3'd2, 8'd6}: begin blocks = {12'd3, 12'd4, 12'd26, 12'd3};
                pi = {5'd15, 5'd10, 5'd6, 5'd9}; padding = 4'd4; end
            {3'd1, 8'd6}: begin blocks = {12'd3, 12'd4, 12'd26, 12'd3};
                pi = {5'd24, 5'd14, 5'd8, 5'd15}; padding = 4'd0; end
            {3'd0, 8'd6}: begin blocks = {12'd3, 12'd5, 12'd25, 12'd3};
                pi = {5'd24, 5'd18, 5'd13, 5'd18}; padding = 4'd0; end
            {3'd4, 8'd7}: begin blocks = {12'd6, 12'd10, 12'd23, 12'd3};
                pi = {5'd5, 5'd4, 5'd2, 5'd3}; padding = 4'd0; end
            {3'd3, 8'd7}: begin blocks = {12'd6, 12'd10, 12'd23, 12'd3};
                pi = {5'd9, 5'd6, 5'd4, 5'd5}; padding = 4'd0; end
            {3'd2, 8'd7}: begin blocks = {12'd6, 12'd12, 12'd21, 12'd3};
                pi = {5'd16, 5'd7, 5'd6, 5'd9}; padding = 4'd0; end
            {3'd1, 8'd7}: begin blocks = {12'd6, 12'd10, 12'd23, 12'd3};
                pi = {5'd23, 5'd13, 5'd8, 5'd13}; padding = 4'd8; end
            {3'd4, 8'd8}: begin blocks = {12'd6, 12'd9, 12'd31, 12'd2};
                pi = {5'd5, 5'd3, 5'd2, 5'd3}; padding = 4'd0; end
            {3'd3, 8'd8}: begin blocks = {12'd6, 12'd9, 12'd33, 12'd0};
                pi = {5'd11, 5'd6, 5'd5, 5'd0}; padding = 4'd0; end
            {3'd2, 8'd8}: begin blocks = {12'd6, 12'd12, 12'd27, 12'd3};
                pi = {5'd16, 5'd8, 5'd6, 5'd9}; padding = 4'd0; end
            {3'd1, 8'd8}: begin blocks = {12'd6, 12'd10, 12'd29, 12'd3};
                pi = {5'd23, 5'd13, 5'd8, 5'd13}; padding = 4'd8; end
            {3'd0, 8'd8}: begin blocks = {12'd6, 12'd11, 12'd28, 12'd3};
                pi = {5'd24, 5'd18, 5'd12, 5'd18}; padding = 4'd4; end
            {3'd4, 8'd10}: begin blocks = {12'd6, 12'd10, 12'd41, 12'd3};
                pi = {5'd6, 5'd3, 5'd2, 5'd3}; padding = 4'd0; end
            {3'd3, 8'd10}: begin blocks = {12'd6, 12'd10, 12'd41, 12'd3};
                pi = {5'd11, 5'd6, 5'd5, 5'd6}; padding = 4'd0; end
            {3'd2, 8'd10}: begin blocks = {12'd6, 12'd11, 12'd40, 12'd3};
                pi = {5'd16, 5'd8, 5'd6, 5'd7}; padding = 4'd0; end
            {3'd1, 8'd10}: begin blocks = {12'd6, 12'd10, 12'd41, 12'd3};
                pi = {5'd23, 5'd13, 5'd8, 5'd13}; padding = 4'd8; end
            {3'd0, 8'd10}: begin blocks = {12'd6, 12'd10, 12'd41, 12'd3};
                pi = {5'd24, 5'd17, 5'd12, 5'd18}; padding = 4'd4; end
            {3'd4, 8'd12}: begin blocks = {12'd7, 12'd9, 12'd53, 12'd3};
                pi = {5'd5, 5'd4, 5'd2, 5'd4}; padding = 4'd0; end
            {3'd3, 8'd12}: begin blocks = {12'd7, 12'd10, 12'd52, 12'd3};
                pi = {5'd9, 5'd6, 5'd4, 5'd6}; padding = 4'd0; end
            {3'd2, 8'd12}: begin blocks = {12'd6, 12'd12, 12'd51, 12'd3};
                pi = {5'd16, 5'd9, 5'd6, 5'd10}; padding = 4'd4; end
            {3'd1, 8'd12}: begin blocks = {12'd6, 12'd10, 12'd53, 12'd3};
                pi = {5'd22, 5'd12, 5'd9, 5'd12}; padding = 4'd0; end
            {3'd0, 8'd12}: begin blocks = {12'd6, 12'd13, 12'd50, 12'd3};
                pi = {5'd24, 5'd18, 5'd13, 5'd19}; padding = 4'd0; end
            {3'd4, 8'd14}: begin blocks = {12'd14, 12'd17, 12'd50, 12'd3};
                pi = {5'd5, 5'd4, 5'd2, 5'd5}; padding = 4'd0; end
            {3'd3, 8'd14}: begin blocks = {12'd11, 12'd21, 12'd49, 12'd3};
                pi = {5'd9, 5'd6, 5'd4, 5'd8}; padding = 4'd0; end
            {3'd2, 8'd14}: begin blocks = {12'd11, 12'd23, 12'd47, 12'd3};
                pi = {5'd16, 5'd8, 5'd6, 5'd9}; padding = 4'd0; end
            {3'd1, 8'd14}: begin blocks = {12'd11, 12'd21, 12'd49, 12'd3};
                pi = {5'd23, 5'd12, 5'd9, 5'd14}; padding = 4'd4; end
            {3'd4, 8'd16}: begin blocks = {12'd12, 12'd19, 12'd62, 12'd3};
                pi = {5'd5, 5'd3, 5'd2, 5'd4}; padding = 4'd0; end
            {3'd3, 8'd16}: begin blocks = {12'd11, 12'd21, 12'd61, 12'd3};
                pi = {5'd11, 5'd6, 5'd5, 5'd7}; padding = 4'd0; end
            {3'd2, 8'd16}: begin blocks = {12'd11, 12'd22, 12'd60, 12'd3};
                pi = {5'd16, 5'd9, 5'd6, 5'd10}; padding = 4'd4; end
            {3'd1, 8'd16}: begin blocks = {12'd11, 12'd21, 12'd61, 12'd3};
                pi = {5'd22, 5'd12, 5'd9, 5'd14}; padding = 4'd0; end
            {3'd0, 8'd16}: begin blocks = {12'd11, 12'd20, 12'd62, 12'd3};
                pi = {5'd24, 5'd17, 5'd13, 5'd19}; padding = 4'd8; end
            {3'd4, 8'd20}: begin blocks = {12'd11, 12'd19, 12'd87, 12'd3};
                pi = {5'd5, 5'd4, 5'd2, 5'd4}; padding = 4'd0; end
            {3'd3, 8'd20}: begin blocks = {12'd11, 12'd23, 12'd83, 12'd3};
                pi = {5'd11, 5'd6, 5'd5, 5'd9}; padding = 4'd0; end
            {3'd2, 8'd20}: begin blocks = {12'd11, 12'd24, 12'd82, 12'd3};
                pi = {5'd16, 5'd8, 5'd6, 5'd11}; padding = 4'd0; end
            {3'd1, 8'd20}: begin blocks = {12'd11, 12'd21, 12'd85, 12'd3};
                pi = {5'd22, 5'd11, 5'd9, 5'd13}; padding = 4'd0; end
            {3'd0, 8'd20}: begin blocks = {12'd11, 12'd22, 12'd84, 12'd3};
                pi = {5'd24, 5'd18, 5'd12, 5'd19}; padding = 4'd0; end
            {3'd4, 8'd24}: begin blocks = {12'd11, 12'd20, 12'd110, 12'd3};
                pi = {5'd6, 5'd4, 5'd2, 5'd5}; padding = 4'd0; end
            {3'd3, 8'd24}: begin blocks = {12'd11, 12'd22, 12'd108, 12'd3};
                pi = {5'd10, 5'd6, 5'd4, 5'd9}; padding = 4'd0; end
            {3'd2, 8'd24}: begin blocks = {12'd11, 12'd24, 12'd106, 12'd3};
                pi = {5'd16, 5'd10, 5'd6, 5'd11}; padding = 4'd0; end
            {3'd1, 8'd24}: begin blocks = {12'd11, 12'd20, 12'd110, 12'd3};
                pi = {5'd22, 5'd13, 5'd9, 5'd13}; padding = 4'd8; end
            {3'd0, 8'd24}: begin blocks = {12'd11, 12'd21, 12'd109, 12'd3};
                pi = {5'd24, 5'd20, 5'd13, 5'd24}; padding = 4'd0; end
            {3'd4, 8'd28}: begin blocks = {12'd12, 12'd22, 12'd131, 12'd3};
                pi = {5'd8, 5'd6, 5'd2, 5'd6}; padding = 4'd4; end
            {3'd3, 8'd28}: begin blocks = {12'd12, 12'd26, 12'd127, 12'd3};
                pi = {5'd12, 5'd8, 5'd4, 5'd11}; padding = 4'd0; end
            {3'd2, 8'd28}: begin blocks = {12'd11, 12'd20, 12'd134, 12'd3};
                pi = {5'd16, 5'd10, 5'd7, 5'd9}; padding = 4'd0; end
            {3'd1, 8'd28}: begin blocks = {12'd11, 12'd22, 12'd132, 12'd3};
                pi = {5'd24, 5'd16, 5'd10, 5'd15}; padding = 4'd0; end
            {3'd0, 8'd28}: begin blocks = {12'd11, 12'd24, 12'd130, 12'd3};
                pi = {5'd24, 5'd20, 5'd12, 5'd20}; padding = 4'd4; end
            {3'd4, 8'd32}: begin blocks = {12'd11, 12'd24, 12'd154, 12'd3};
                pi = {5'd6, 5'd5, 5'd2, 5'd5}; padding = 4'd0; end
            {3'd3, 8'd32}: begin blocks = {12'd11, 12'd24, 12'd154, 12'd3};
                pi = {5'd12, 5'd9, 5'd5, 5'd10}; padding = 4'd4; end
            {3'd2, 8'd32}: begin blocks = {12'd11, 12'd27, 12'd151, 12'd3};
                pi = {5'd16, 5'd10, 5'd7, 5'd10}; padding = 4'd0; end
            {3'd1, 8'd32}: begin blocks = {12'd11, 12'd22, 12'd156, 12'd3};
                pi = {5'd24, 5'd14, 5'd10, 5'd13}; padding = 4'd8; end
            {3'd0, 8'd32}: begin blocks = {12'd11, 12'd26, 12'd152, 12'd3};
                pi = {5'd24, 5'd19, 5'd14, 5'd18}; padding = 4'd4; end
            {3'd4, 8'd40}: begin blocks = {12'd11, 12'd26, 12'd200, 12'd3};
                pi = {5'd8, 5'd5, 5'd2, 5'd6}; padding = 4'd4; end
            {3'd3, 8'd40}: begin blocks = {12'd11, 12'd25, 12'd201, 12'd3};
                pi = {5'd13, 5'd9, 5'd5, 5'd10}; padding = 4'd8; end
            {3'd1, 8'd40}: begin blocks = {12'd11, 12'd26, 12'd200, 12'd3};
                pi = {5'd24, 5'd17, 5'd9, 5'd17}; padding = 4'd0; end
            {3'd4, 8'd48}: begin blocks = {12'd11, 12'd27, 12'd247, 12'd3};
                pi = {5'd8, 5'd6, 5'd2, 5'd7}; padding = 4'd0; end
            {3'd2, 8'd48}: begin blocks = {12'd11, 12'd24, 12'd250, 12'd3};
                pi = {5'd16, 5'd9, 5'd7, 5'd10}; padding = 4'd4; end
            {3'd0, 8'd48}: begin blocks = {12'd12, 12'd28, 12'd245, 12'd3};
                pi = {5'd24, 5'd20, 5'd14, 5'd23}; padding = 4'd8; end
            default: begin
                exists = 1'b0;
                blocks = 48'd0;
                pi = 20'd0;
                padding = 4'd0;
            end
        endcase
    end
endmodule
