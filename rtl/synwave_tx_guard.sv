// =============================================================================
// SYNWAVE - rtl/synwave_tx_guard.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Transmit is off after reset and needs every condition. Losing one (reset, arm, interlock, clock lock) drops the output
// at once, without waiting for the clock, and the guard latches off: it comes back only when, with the reset released,
// the interlock closed and the clock locked, `armed` is first seen at 0 and then rises again. Nothing rearms by itself.
// Inputs are synchronised to `clk`; only the way off is asynchronous. A clock that stops while `clock_locked` stays
// high is not detected here: that needs a second, independent clock or an external hardware inhibit.
module synwave_tx_guard (
    input  logic clk,
    input  logic rst_n,
    input  logic armed,
    input  logic interlock_closed,
    input  logic clock_locked,
    output logic tx_enable
);
    // Low while a cause of trip is present, and while the arm request is down too.
    wire cause_n = rst_n & interlock_closed & clock_locked;
    wire off_n = cause_n & armed;

    logic [1:0] released;   // the causes have been clear for two clock edges
    logic [1:0] armed_sync; // `armed` in the clock domain; assumed high until seen low
    logic       ready;      // `armed` was seen low with the causes clear: the next rise may enable
    logic       permitted;

    always_ff @(posedge clk or negedge cause_n) begin
        if (!cause_n) begin
            released <= 2'b00;
            armed_sync <= 2'b11;
            ready <= 1'b0;
        end else begin
            released <= {released[0], 1'b1};
            armed_sync <= {armed_sync[0], armed};
            // One rise of the arm request is used up, whether or not it enables the output.
            if (released[1] && !armed_sync[1]) ready <= 1'b1;
            else if (armed_sync[1]) ready <= 1'b0;
        end
    end

    always_ff @(posedge clk or negedge off_n) begin
        if (!off_n) permitted <= 1'b0;
        else if (ready && armed_sync[1]) permitted <= 1'b1;
    end

    assign tx_enable = permitted & off_n;
endmodule
