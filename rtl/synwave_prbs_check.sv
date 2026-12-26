// =============================================================================
// SYNWAVE - rtl/synwave_prbs_check.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Receiver of the pattern of synwave_prbs_gen. It takes its state from the bits received, is locked after LOCK_WORDS words
// in a row that agree with the prediction, and then runs on its own, so one wrong bit is counted once. A line of zeros
// never locks. LOSS_WORDS words in a row with more than WORD_ERRORS wrong bits lose the lock, which is counted, and the
// search starts again. `clear` empties everything.
module synwave_prbs_check #(
    parameter LOCK_WORDS = 4,
    parameter LOSS_WORDS = 3,
    parameter WORD_ERRORS = 8
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear,
    input  logic        sel15,
    input  logic        in_valid,
    input  logic [31:0] in_word,
    output logic        locked,
    output logic [31:0] words_checked,  // while locked
    output logic [31:0] error_bits,     // while locked; stops at its largest value
    output logic [15:0] sync_losses
);
    logic [14:0] state, state_after;
    logic [31:0] expected, difference;
    logic        feedback, seeded;
    integer      b, errors, agreed, bad_words;

    always @* begin
        state_after = state;
        for (b = 31; b >= 0; b = b - 1) begin
            feedback = sel15 ? state_after[14] ^ state_after[13] : state_after[6] ^ state_after[5];
            expected[b] = feedback;
            state_after = {state_after[13:0], feedback};
        end
        difference = in_word ^ expected;
        errors = 0;
        for (b = 0; b < 32; b = b + 1) errors = errors + difference[b];
    end

    wire seed_usable = seeded && (sel15 ? |state : |state[6:0]);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= 15'd0;
            seeded <= 1'b0;
            locked <= 1'b0;
            agreed <= 0;
            bad_words <= 0;
            words_checked <= 32'd0;
            error_bits <= 32'd0;
            sync_losses <= 16'd0;
        end else if (clear) begin
            state <= 15'd0;
            seeded <= 1'b0;
            locked <= 1'b0;
            agreed <= 0;
            bad_words <= 0;
            words_checked <= 32'd0;
            error_bits <= 32'd0;
            sync_losses <= 16'd0;
        end else if (in_valid) begin
            if (!locked) begin
                state <= in_word[14:0];  // the last bits received
                seeded <= 1'b1;
                if (seed_usable && errors == 0) begin
                    if (agreed == LOCK_WORDS - 1) begin
                        locked <= 1'b1;
                        agreed <= 0;
                        bad_words <= 0;
                    end else agreed <= agreed + 1;
                end else agreed <= 0;
            end else begin
                state <= state_after;
                words_checked <= words_checked + 32'd1;
                error_bits <= error_bits > 32'hFFFFFFFF - errors ? 32'hFFFFFFFF : error_bits + errors;
                if (errors > WORD_ERRORS) begin
                    if (bad_words == LOSS_WORDS - 1) begin
                        locked <= 1'b0;
                        seeded <= 1'b0;
                        sync_losses <= sync_losses + 16'd1;
                    end else bad_words <= bad_words + 1;
                end else bad_words <= 0;
            end
        end
    end
endmodule
