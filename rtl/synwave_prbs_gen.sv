// =============================================================================
// SYNWAVE - rtl/synwave_prbs_gen.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Test pattern for the digital path: PRBS7 (x^7 + x^6 + 1) or PRBS15 (x^15 + x^14 + 1), 32 bits per step, bit 31 first in
// time. A step is taken on `next`; `clear` starts the sequence again from all ones. Change `sel15` only with `clear`.
module synwave_prbs_gen (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear,
    input  logic        sel15,
    input  logic        next,
    output logic [31:0] word
);
    logic [14:0] state, state_after;
    logic        feedback;
    integer      b;

    always @* begin
        state_after = state;
        for (b = 31; b >= 0; b = b - 1) begin
            feedback = sel15 ? state_after[14] ^ state_after[13] : state_after[6] ^ state_after[5];
            word[b] = feedback;
            state_after = {state_after[13:0], feedback};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) state <= 15'h7FFF;
        else if (clear) state <= 15'h7FFF;
        else if (next) state <= state_after;
    end
endmodule
