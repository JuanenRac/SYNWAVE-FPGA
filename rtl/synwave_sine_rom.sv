// =============================================================================
// SYNWAVE - rtl/synwave_sine_rom.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Sine of 12 bits of phase from a quarter-wave table: out = 32767 sin(2 pi (phase + 0.5) / 4096), registered when `en` is 1.
// The table is written by tb/model/fm_model.py and read from the directory the tool runs in (the repository root).
module synwave_sine_rom #(
    parameter TABLE = "rtl/synwave_sine_table.hex"
) (
    input  logic               clk,
    input  logic               en,
    input  logic        [11:0] phase,
    output logic signed [15:0] out
);
    logic [15:0] quarter [0:1023];

    initial $readmemh(TABLE, quarter);

    wire [9:0]  index = phase[10] ? ~phase[9:0] : phase[9:0];

    always_ff @(posedge clk) begin
        if (en) out <= phase[11] ? -$signed(quarter[index]) : $signed(quarter[index]);
    end
endmodule
