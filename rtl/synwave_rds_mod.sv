// =============================================================================
// SYNWAVE - rtl/synwave_rds_mod.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// RDS baseband (IEC 62106): differential encoding, biphase symbols and the cos(pi f td / 4) shaping filter.
// The bit clock is the pilot divided by 16 (1187.5 bit/s), so the caller gives the position inside the bit as 1/256 steps.
// `take_bit` is 1 on the first sample of a bit: `bit_in` is taken then. `shaped` is registered when `en` is 1.
// The pulse table (four bits long) is written by tb/model/fm_model.py; the sum of the four taps never exceeds 32767.
module synwave_rds_mod #(
    parameter TABLE = "rtl/synwave_rds_pulse.hex"
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               take_bit,
    input  logic               bit_in,
    input  logic               en,
    input  logic        [7:0]  position,
    output logic signed [15:0] shaped
);
    logic [15:0] pulse [0:1023];

    initial $readmemh(TABLE, pulse);

    logic       encoded;  // previous differentially encoded bit
    logic [3:0] symbols;  // [0] is the newest
    logic [3:0] present;  // nothing is sent for a bit that was never given

    // One tap per bit still inside the filter: plus or minus the pulse, or nothing.
    wire signed [17:0] value0 = $signed({{2{pulse[{2'd0, position}][15]}}, pulse[{2'd0, position}]});
    wire signed [17:0] value1 = $signed({{2{pulse[{2'd1, position}][15]}}, pulse[{2'd1, position}]});
    wire signed [17:0] value2 = $signed({{2{pulse[{2'd2, position}][15]}}, pulse[{2'd2, position}]});
    wire signed [17:0] value3 = $signed({{2{pulse[{2'd3, position}][15]}}, pulse[{2'd3, position}]});
    wire signed [17:0] tap0 = !present[0] ? 18'sd0 : symbols[0] ? value0 : -value0;
    wire signed [17:0] tap1 = !present[1] ? 18'sd0 : symbols[1] ? value1 : -value1;
    wire signed [17:0] tap2 = !present[2] ? 18'sd0 : symbols[2] ? value2 : -value2;
    wire signed [17:0] tap3 = !present[3] ? 18'sd0 : symbols[3] ? value3 : -value3;
    wire signed [17:0] sum = tap0 + tap1 + tap2 + tap3;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            encoded <= 1'b0;
            symbols <= 4'b0000;
            present <= 4'b0000;
            shaped <= 16'sd0;
        end else begin
            if (take_bit) begin
                encoded <= encoded ^ bit_in;
                symbols <= {symbols[2:0], encoded ^ bit_in};
                present <= {present[2:0], 1'b1};
            end
            if (en) shaped <= sum[15:0];
        end
    end
endmodule
