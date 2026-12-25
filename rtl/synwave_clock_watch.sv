// =============================================================================
// SYNWAVE - rtl/synwave_clock_watch.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Counts a watched clock against an independent one, in windows: a stopped, slow or fast clock is seen even when its
// lock signal stays high. The watched clock is divided before it crosses. `ok` needs one whole window with between
// MIN_EDGES and MAX_EDGES edges of the divided signal, and drops at the end of the first window outside them, so a
// stop is seen within two windows. Left at zero, the figures of a unit not being known, it is never ok. `beat` changes at
// the end of each good window, for a circuit outside the FPGA that sees this clock stop: nothing inside can.
module synwave_clock_watch #(
    parameter int WINDOW_CYCLES = 0,
    parameter int MIN_EDGES = 0,
    parameter int MAX_EDGES = 0,
    parameter int DIV_BITS = 3        // one edge of the divided signal for 2^(DIV_BITS-1) cycles of the watched clock
) (
    input  logic mon_clk,
    input  logic clk,
    input  logic rst_n,
    output logic ok,
    output logic beat
);
    localparam int WIDTH = $clog2(WINDOW_CYCLES + 2);
    localparam logic [WIDTH-1:0] LAST = WINDOW_CYCLES > 0 ? WINDOW_CYCLES - 1 : 0;
    localparam logic [WIDTH-1:0] LOW = MIN_EDGES;
    localparam logic [WIDTH-1:0] HIGH = MAX_EDGES;

    logic [DIV_BITS-1:0] divider;
    always_ff @(posedge mon_clk or negedge rst_n) begin
        if (!rst_n) divider <= '0;
        else divider <= divider + 1'b1;
    end

    logic [2:0]       taken;
    logic [WIDTH-1:0] place, edges;
    wire              edge_seen = taken[2] ^ taken[1];
    wire [WIDTH-1:0]  total = edges + {{(WIDTH-1){1'b0}}, edge_seen};
    wire              good = WINDOW_CYCLES > 0 && MIN_EDGES > 0 && total >= LOW && total <= HIGH;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            taken <= 3'b000;
            place <= '0;
            edges <= '0;
            ok <= 1'b0;
            beat <= 1'b0;
        end else begin
            taken <= {taken[1:0], divider[DIV_BITS-1]};
            if (place == LAST) begin
                place <= '0;
                edges <= '0;
                ok <= good;
                if (good) beat <= ~beat;
            end else begin
                place <= place + 1'b1;
                edges <= total;
            end
        end
    end
endmodule
