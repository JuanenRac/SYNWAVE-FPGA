// =============================================================================
// SYNWAVE - rtl/synwave_tx_guard.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Transmit is off after reset and needs every condition; an open interlock drops the output at once, without waiting for the clock.
module synwave_tx_guard (
    input  logic clk,
    input  logic rst_n,
    input  logic armed,
    input  logic interlock_closed,
    input  logic clock_locked,
    output logic tx_enable
);
    logic permitted;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) permitted <= 1'b0;
        else permitted <= armed & interlock_closed & clock_locked;
    end

    assign tx_enable = permitted & interlock_closed;
endmodule
