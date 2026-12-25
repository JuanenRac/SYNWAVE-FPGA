// =============================================================================
// SYNWAVE - rtl/synwave_tx_guard.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Transmit is off after reset. Arming leaves the output muted: it needs `armed` and then, as a later and separate action,
// `tx_cmd`. Each of the two is taken only as a rise the clock has seen: `armed` must be seen at 0 with the reset released,
// the interlock closed and the clock locked, and then at 1; `tx_cmd` must be seen at 0 while armed, and then at 1. A request
// already high out of reset, after a trip or at the moment of arming does nothing. Losing a cause or `armed` drops the output
// at once, without waiting for the clock, and disarms; dropping `tx_cmd` mutes at once and stays armed. Nothing comes back
// by itself. Inputs are synchronised to `clk`; only the way off is asynchronous. A clock that stops while `clock_locked`
// stays high is not detected here: rtl/synwave_clock_watch.sv does that with a second clock, and it takes an external
// hardware inhibit for that second clock to stop.
module synwave_tx_guard (
    input  logic clk,
    input  logic rst_n,
    input  logic armed,
    input  logic tx_cmd,
    input  logic interlock_closed,
    input  logic clock_locked,
    output logic tx_enable,
    output logic armed_state   // armed, muted or not: for what may only change while disarmed
);
    // Low while a cause of trip is present; then also while the arm request is down; then also while the command is down.
    wire cause_n = rst_n & interlock_closed & clock_locked;
    wire arm_n = cause_n & armed;
    wire off_n = arm_n & tx_cmd;

    logic [1:0] released;   // the causes have been clear for two clock edges
    logic [1:0] armed_sync; // `armed` in the clock domain; assumed high until seen low
    logic       arm_ready;  // `armed` was seen low with the causes clear: the next rise arms
    logic       is_armed;   // armed and muted until a command
    logic [1:0] cmd_sync;   // `tx_cmd` in the clock domain while armed; assumed high until seen low
    logic       cmd_ready;  // `tx_cmd` was seen low while armed: the next rise transmits
    logic       permitted;

    always_ff @(posedge clk or negedge cause_n) begin
        if (!cause_n) begin
            released <= 2'b00;
            armed_sync <= 2'b11;
            arm_ready <= 1'b0;
        end else begin
            released <= {released[0], 1'b1};
            armed_sync <= {armed_sync[0], armed};
            // One rise of the arm request is used up, whether or not it arms.
            if (released[1] && !armed_sync[1]) arm_ready <= 1'b1;
            else if (armed_sync[1]) arm_ready <= 1'b0;
        end
    end

    always_ff @(posedge clk or negedge arm_n) begin
        if (!arm_n) is_armed <= 1'b0;
        else if (arm_ready && armed_sync[1]) is_armed <= 1'b1;
    end

    // Only what is sampled after arming counts for the command.
    always_ff @(posedge clk or negedge arm_n) begin
        if (!arm_n) begin
            cmd_sync <= 2'b11;
            cmd_ready <= 1'b0;
        end else if (!is_armed) begin
            cmd_sync <= 2'b11;
            cmd_ready <= 1'b0;
        end else begin
            cmd_sync <= {cmd_sync[0], tx_cmd};
            if (!cmd_sync[1]) cmd_ready <= 1'b1;
            else cmd_ready <= 1'b0;
        end
    end

    always_ff @(posedge clk or negedge off_n) begin
        if (!off_n) permitted <= 1'b0;
        else if (cmd_ready && cmd_sync[1]) permitted <= 1'b1;
    end

    assign tx_enable = permitted & off_n;
    assign armed_state = is_armed & arm_n;
endmodule
