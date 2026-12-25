// =============================================================================
// SYNWAVE - rtl/synwave_heartbeat_watch.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Watches the heartbeat of the host, given as the value of its register already in this clock. It is alive only after a
// session was opened and a first value other than zero was written after it, and only a value later than the one before
// renews it (0 < new - previous < 2^31, so the count may wrap). A repeated or older value does not. `alive` drops after
// LIMIT_CYCLES without a renewal. Left at zero, the limit of a unit not being known, it is never alive. It only takes
// permission away: a heartbeat that comes back arms nothing.
module synwave_heartbeat_watch #(
    parameter int LIMIT_CYCLES = 0
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        session_start,   // one pulse: the host opened a new session
    input  logic [31:0] value,
    output logic        alive
);
    localparam int WIDTH = $clog2(LIMIT_CYCLES + 2);
    localparam logic [WIDTH-1:0] LIMIT = LIMIT_CYCLES;

    logic             opened, beating;
    logic [31:0]      last;
    logic [WIDTH-1:0] age;

    wire [31:0] step = value - last;
    wire        advances = beating ? (step != 32'd0 && !step[31]) : (value != last && value != 32'd0);

    assign alive = opened && beating && age < LIMIT;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            opened <= 1'b0;
            beating <= 1'b0;
            last <= 32'd0;
            age <= '0;
        end else if (session_start) begin
            opened <= 1'b1;
            beating <= 1'b0;
            last <= value;        // what was already there does not count
            age <= '0;
        end else if (opened && advances) begin
            beating <= 1'b1;
            last <= value;
            age <= '0;
        end else if (beating && age < LIMIT) begin
            age <= age + 1'b1;
        end
    end
endmodule
