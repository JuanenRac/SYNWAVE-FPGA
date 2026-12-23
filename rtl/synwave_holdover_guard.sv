// =============================================================================
// SYNWAVE - rtl/synwave_holdover_guard.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The back-up of the software holdover limit, with its own count of seconds without the external reference. It blocks
// arming a profile that needs a reference while there is none, and latches `cut` when the count passes the limit of the
// profile plus a grace time for the software to stop first. The count starts once a reference has been seen or a stored
// count has been loaded; a load only raises it, so restarting does not give time back. It is cleared by a reference held
// for RECOVER_S, or by `renew` (a new order of a person) for a profile that needs no reference. It only takes away:
// `cut` low and `arm_blocked` low give no permission. Not wired to the transmit guard in this repository.
// The times of a unit are given at build time from a private file. Left at zero, the guard blocks arming and cuts.
module synwave_holdover_guard #(
    parameter int FM_LIMIT_S  = 0,
    parameter int DAB_LIMIT_S = 0,
    parameter int GRACE_S     = 0,
    parameter int RECOVER_S   = 0
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        tick_1s,
    input  logic        reference_valid,
    input  logic        profile_dab,
    input  logic        profile_sfn,
    input  logic        load,
    input  logic [31:0] load_spent_s,
    input  logic        renew,
    output logic        arm_blocked,
    output logic        cut,
    output logic [31:0] spent_s
);
    logic counting;
    logic [31:0] good_s;
    logic renew_was_low;

    wire needs_reference = profile_dab | profile_sfn;
    wire [31:0] limit = profile_dab ? DAB_LIMIT_S : FM_LIMIT_S;
    wire [31:0] cut_at = limit + GRACE_S;
    wire renewing = renew & renew_was_low & ~needs_reference;

    wire configured = (FM_LIMIT_S > 0) && (DAB_LIMIT_S > 0) && (RECOVER_S > 0);

    assign arm_blocked = ~configured | (~reference_valid & (needs_reference | (spent_s >= limit)));
    assign cut = ~configured | (~reference_valid & (spent_s >= cut_at));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            spent_s <= 32'd0;
            good_s <= 32'd0;
            counting <= 1'b0;
            renew_was_low <= 1'b0;
        end else begin
            renew_was_low <= ~renew;
            if (reference_valid) counting <= 1'b1;
            if (load && load_spent_s > spent_s) begin
                spent_s <= load_spent_s;
                counting <= 1'b1;
            end else if (renewing) begin
                spent_s <= 32'd0;
            end else if (reference_valid && good_s >= RECOVER_S) begin
                spent_s <= 32'd0;
            end else if (tick_1s && !reference_valid && counting && spent_s != 32'hFFFF_FFFF) begin
                spent_s <= spent_s + 32'd1;
            end
            if (!reference_valid) good_s <= 32'd0;
            else if (tick_1s && good_s < RECOVER_S) good_s <= good_s + 32'd1;
        end
    end
endmodule
