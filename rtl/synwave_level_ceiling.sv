// =============================================================================
// SYNWAVE - rtl/synwave_level_ceiling.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// A ceiling of the digital level that the FPGA keeps and does not go past, whatever the software asks. The level asked
// for is the gain of the sum times the added gains of the active channels, unsigned Q0.32, compared exactly and never
// trimmed. It is set only while disarmed with the mute read back, and never to zero. Only the power-on reset clears it:
// a bus reset or a new session of the host does not reach this block. Without a ceiling nothing may be armed. It only
// takes away: `arm_blocked` low gives no permission. It protects against a fault of the program, not against a host that
// has been taken over, which can set another ceiling while muted. It limits the digital signal, not the power on air.
// Joined to the transmit guard and the sum of carriers in rtl/synwave_rf_gate.sv; checked in simulation only, not
// synthesised or timed.
module synwave_level_ceiling #(
    parameter int CHANNELS = 4
) (
    input  logic                     clk,
    input  logic                     por_n,
    input  logic                     set_req,
    input  logic [31:0]              set_value,
    input  logic                     disarmed,
    input  logic                     mute_confirmed,
    input  logic [31:0]              sum_gain,
    input  logic [CHANNELS*32-1:0]   channel_gain,
    input  logic [CHANNELS-1:0]      channel_active,
    output logic                     set_done,
    output logic [1:0]               set_result,
    output logic [31:0]              ceiling,
    output logic                     over,
    output logic                     arm_blocked
);
    localparam logic [1:0] RESULT_OK = 2'd0, RESULT_BAD_STATE = 2'd1, RESULT_NOT_MUTED = 2'd2, RESULT_OUT_OF_RANGE = 2'd3;
    localparam int SUM_W = 32 + $clog2(CHANNELS + 1);

    logic [SUM_W-1:0]      total;
    logic [SUM_W+32-1:0]   demand;    // Q0.64

    always_comb begin
        total = '0;
        for (int i = 0; i < CHANNELS; i = i + 1)
            if (channel_active[i]) total = total + SUM_W'(channel_gain[i*32 +: 32]);
        demand = (SUM_W+32)'(total) * (SUM_W+32)'(sum_gain);
    end

    assign over = demand > (SUM_W+32)'({ceiling, 32'd0});
    assign arm_blocked = (ceiling == 32'd0) | over;

    always_ff @(posedge clk or negedge por_n) begin
        if (!por_n) begin
            ceiling <= 32'd0;
            set_done <= 1'b0;
            set_result <= RESULT_OK;
        end else begin
            set_done <= set_req;
            if (set_req) begin
                if (!disarmed) set_result <= RESULT_BAD_STATE;
                else if (!mute_confirmed) set_result <= RESULT_NOT_MUTED;
                else if (set_value == 32'd0) set_result <= RESULT_OUT_OF_RANGE;
                else begin
                    set_result <= RESULT_OK;
                    ceiling <= set_value;
                end
            end
        end
    end
endmodule
