// =============================================================================
// SYNWAVE - rtl/synwave_gain_ramp.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Takes one level (Q1.17) from the value it has to a new one in a straight line over `ramp_ms` milliseconds. `load` takes
// `value`: with a time of zero it is applied at once, and so it is while `snap` is high (nothing is on air). A load of
// the value already asked for, with a time, leaves a running ramp as it is. It moves one step of the level per `clk` at
// most. Every value on the way lies between the old one and the new one. Simulation only: not synthesised or timed.
module synwave_gain_ramp #(
    parameter int CLK_PER_MS = 122_880       // `clk` cycles of one millisecond; 0 = every level is applied at once
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        snap,
    input  logic        load,
    input  logic [16:0] value,
    input  logic [15:0] ramp_ms,
    output logic [16:0] now,
    output logic        moving
);
    logic [16:0] target, delta;
    logic [47:0] span, error;                // the ramp in `clk` cycles, and the part of a step gathered

    wire [47:0] asked_span = 48'(ramp_ms) * 48'(CLK_PER_MS);
    wire [47:0] gathered = error + 48'(delta);

    assign moving = now != target;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            target <= 17'd0;
            delta <= 17'd0;
            span <= 48'd0;
            error <= 48'd0;
            now <= 17'd0;
        end else if (load && (value != target || asked_span == 48'd0)) begin
            target <= value;
            delta <= value > now ? value - now : now - value;
            span <= asked_span;
            error <= 48'd0;
            if (snap || asked_span == 48'd0) now <= value;
        end else if (snap) begin
            now <= target;
        end else if (moving) begin
            if (gathered >= span) begin
                error <= gathered - span;
                now <= now < target ? now + 17'd1 : now - 17'd1;
            end else begin
                error <= gathered;
            end
        end
    end
endmodule
