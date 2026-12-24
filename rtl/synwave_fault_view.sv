// =============================================================================
// SYNWAVE - rtl/synwave_fault_view.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Copy of a word of the safety clock in the bus clock, by request and acknowledge: the word does not change while the other
// side takes it. A bus reset empties the copy (`valid` = 0) and the next exchange rebuilds it; the source is untouched.
// Only `cfg_rst_n` resets the sending side. It carries reading only: nothing comes back to the safety block.
module synwave_fault_view #(
    parameter int WIDTH = 32
) (
    input  logic             safe_clk,
    input  logic             cfg_rst_n,
    input  logic [WIDTH-1:0] safe_word,
    input  logic             bus_clk,
    input  logic             bus_rst_n,
    output logic [WIDTH-1:0] bus_word,
    output logic             valid
);
    logic             req, ack;
    logic [WIDTH-1:0] held;
    logic [1:0]       ack_sync, req_sync;

    always_ff @(posedge safe_clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            req <= 1'b0;
            held <= '0;
            ack_sync <= 2'b00;
        end else begin
            ack_sync <= {ack_sync[0], ack};
            if (ack_sync[1] == req) begin
                held <= safe_word;
                req <= ~req;
            end
        end
    end

    always_ff @(posedge bus_clk) begin
        if (!bus_rst_n) begin
            req_sync <= 2'b00;
            ack <= 1'b0;
            bus_word <= '0;
            valid <= 1'b0;
        end else begin
            req_sync <= {req_sync[0], req};
            if (req_sync[1] != ack) begin
                bus_word <= held;
                valid <= 1'b1;
                ack <= req_sync[1];
            end
        end
    end
endmodule
