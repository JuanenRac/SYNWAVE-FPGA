// =============================================================================
// SYNWAVE - rtl/synwave_mute_check.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Silence is confirmed by three readings that agree: the mute order, the permission chain (`permit_fb`, absent) and the RF
// detector (`mute_fb`, silent, only while `fb_valid`). A mute order that is not confirmed within DEADLINE_CYCLES latches
// `mismatch`; the time of a unit is given at build time and, left at zero, a disagreement latches at once. It clears only with a new rise of `fault_ack` while the silence is confirmed. It only observes: nothing here
// gives permission; rtl/synwave_rf_gate.sv takes it away with it. The other way round, a detector that keeps reading
// silent while the signal is being emitted (`emitting`) for more than BLIND_CYCLES is blind and latches `blind`; it clears
// like `mismatch`.
module synwave_mute_check #(
    parameter int DEADLINE_CYCLES = 0,
    parameter int BLIND_CYCLES = 0
) (
    input  logic clk,
    input  logic rst_n,
    input  logic mute_requested,
    input  logic mute_fb,
    input  logic permit_fb,
    input  logic fb_valid,
    input  logic fault_ack,
    input  logic emitting,        // a signal above zero is going out
    output logic confirmed,
    output logic mismatch,
    output logic blind
);
    localparam int WIDTH = $clog2(DEADLINE_CYCLES + 2);
    localparam logic [WIDTH-1:0] LIMIT = DEADLINE_CYCLES;

    // {fault_ack, fb_valid, permit_fb, mute_fb, mute_requested} through two flip-flops.
    logic [4:0] meta, seen;
    logic [WIDTH-1:0] count;
    logic ack_was_low;

    wire requested = seen[0];
    wire silent = seen[1];
    wire permitted = seen[2];
    wire valid = seen[3];
    wire ack = seen[4];
    wire agreed = requested & valid & silent & ~permitted;

    assign confirmed = agreed;

    localparam int BLIND_WIDTH = $clog2(BLIND_CYCLES + 2);
    localparam logic [BLIND_WIDTH-1:0] BLIND_LIMIT = BLIND_CYCLES;
    logic [1:0]             emitting_sync;
    logic [BLIND_WIDTH-1:0] blind_count;
    wire                    deaf = emitting_sync[1] & valid & silent;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            emitting_sync <= 2'b00;
            blind_count <= '0;
            blind <= 1'b0;
        end else begin
            emitting_sync <= {emitting_sync[0], emitting};
            if (!deaf) blind_count <= '0;
            else if (blind_count != BLIND_LIMIT) blind_count <= blind_count + 1'b1;
            if (deaf && blind_count == BLIND_LIMIT) blind <= 1'b1;
            else if (agreed && ack && ack_was_low) blind <= 1'b0;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            meta <= 5'd0;
            seen <= 5'd0;
            count <= '0;
            ack_was_low <= 1'b0;
            mismatch <= 1'b0;
        end else begin
            meta <= {fault_ack, fb_valid, permit_fb, mute_fb, mute_requested};
            seen <= meta;
            ack_was_low <= ~ack;
            if (!requested || agreed) count <= '0;
            else if (count != LIMIT) count <= count + 1'b1;
            if (requested && !agreed && count == LIMIT) mismatch <= 1'b1;
            else if (agreed && ack && ack_was_low) mismatch <= 1'b0;
        end
    end
endmodule
