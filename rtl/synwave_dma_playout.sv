// =============================================================================
// SYNWAVE - rtl/synwave_dma_playout.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Samples between the DMA reader (`bus_clk`) and the sample clock (`clk`), in two blocks: one is played while the other is
// filled. A word is Q in the upper half and I in the lower one. A block is handed over only when it is complete, so one
// that faulted is never played, and it is played once. With nothing to play the samples are zero and `feeding` is low,
// and the gap is counted. It touches no permission. Checked in simulation only.
module synwave_dma_playout #(
    parameter int WORDS = 1024                 // of one block; a power of two
) (
    input  logic        bus_clk,
    input  logic        clk,
    input  logic        rst_n,
    // Fill side.
    input  logic        wr_valid,
    input  logic [13:0] wr_index,
    input  logic [31:0] wr_data,
    input  logic        done,          // the whole block is written
    output logic        room,          // a new block may be fetched
    // Sample side.
    output logic [15:0] out_i,
    output logic [15:0] out_q,
    output logic        feeding,
    output logic [31:0] gaps           // times the samples stopped after they had started
);
    localparam int ADDR_W = $clog2(WORDS);

    logic [31:0]       buffer [0:2*WORDS-1];
    logic [ADDR_W:0]   count0, count1;
    logic [1:0]        given, taken;              // toggles: they differ while a block waits to be played
    logic [1:0]        given_meta, given_sync, taken_meta, taken_sync;
    logic              fill, play;                // the block being written, the block being played
    logic [ADDR_W-1:0] place;

    assign room = given[fill] == taken_sync[fill];

    always_ff @(posedge bus_clk) begin
        if (rst_n && wr_valid && room && wr_index < 14'(WORDS))
            buffer[{fill, wr_index[ADDR_W-1:0]}] <= wr_data;
    end

    always_ff @(posedge bus_clk or negedge rst_n) begin
        if (!rst_n) begin
            count0 <= '0;
            count1 <= '0;
            given <= 2'b00;
            fill <= 1'b0;
            taken_meta <= 2'b00;
            taken_sync <= 2'b00;
        end else begin
            taken_meta <= taken;
            taken_sync <= taken_meta;
            if (done && room) begin
                // The reader is past the last word here.
                if (fill) count1 <= wr_index[ADDR_W:0];
                else count0 <= wr_index[ADDR_W:0];
                given[fill] <= ~given[fill];
                fill <= ~fill;
            end
        end
    end

    wire waiting = given_sync[play] != taken[play];
    wire last = {1'b0, place} + 1'b1 >= (play ? count1 : count0);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            given_meta <= 2'b00;
            given_sync <= 2'b00;
            taken <= 2'b00;
            play <= 1'b0;
            place <= '0;
            out_i <= 16'd0;
            out_q <= 16'd0;
            feeding <= 1'b0;
            gaps <= 32'd0;
        end else begin
            given_meta <= given;
            given_sync <= given_meta;
            if (waiting) begin
                out_i <= buffer[{play, place}][15:0];
                out_q <= buffer[{play, place}][31:16];
                feeding <= 1'b1;
                if (last) begin
                    place <= '0;
                    taken[play] <= ~taken[play];
                    play <= ~play;
                end else begin
                    place <= place + 1'b1;
                end
            end else begin
                out_i <= 16'd0;
                out_q <= 16'd0;
                feeding <= 1'b0;
                if (feeding) gaps <= gaps + 32'd1;
            end
        end
    end
endmodule
