// =============================================================================
// SYNWAVE - rtl/synwave_order_bridge.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Carries the ceiling, level and fault clear orders of rtl/synwave_msg_engine.sv from the bus clock to the clocks of the
// gate and brings their results back, each by a toggle and its acknowledge. It also keeps the level that is applied and
// the one the committed configuration loaded (the plain load port stands for the commit), so that a level order changes
// one gain of the applied set. A fault clear first raises the acknowledge of the mute check, then asks the fault latch to
// clear. It adds no permission: every order still passes the checks of the gate. Simulation only: not synthesised.
module synwave_order_bridge #(
    parameter int CHANNELS = 4
) (
    input  logic                    bus_clk,
    input  logic                    clk,
    input  logic                    safe_clk,
    input  logic                    cfg_rst_n,
    // Bus side.
    input  logic                    ceiling_go,
    input  logic [31:0]             ceiling_value,
    output logic                    ceiling_answer,
    output logic [1:0]              ceiling_result,
    output logic [31:0]             ceiling_stored,
    input  logic                    level_go,
    input  logic [7:0]              level_channel,
    input  logic [31:0]             level_gain,
    input  logic [15:0]             level_ramp_ms,     // held until the answer, like the gain
    output logic                    level_answer,
    output logic [1:0]              level_result,
    output logic [31:0]             committed_sum,
    output logic [CHANNELS*32-1:0]  committed_gain,
    output logic [CHANNELS-1:0]     committed_active,
    input  logic                    clear_go,
    input  logic [31:0]             clear_bits,
    input  logic [31:0]             clear_event,
    output logic                    clear_answer,
    output logic [1:0]              clear_result,
    output logic                    clear_muted,
    output logic [12:0]             clear_left,
    // Sample clock side.
    input  logic                    port_ceiling_req,
    input  logic [31:0]             port_ceiling_value,
    input  logic                    port_load_req,
    input  logic [31:0]             port_load_sum,
    input  logic [CHANNELS*32-1:0]  port_load_gain,
    input  logic [CHANNELS-1:0]     port_load_active,
    output logic                    gate_ceiling_req,
    output logic [31:0]             gate_ceiling_value,
    input  logic                    gate_ceiling_done,
    input  logic [1:0]              gate_ceiling_result,
    input  logic [31:0]             gate_ceiling,
    output logic                    gate_load_req,
    output logic [31:0]             gate_load_sum,
    output logic [CHANNELS*32-1:0]  gate_load_gain,
    output logic [CHANNELS-1:0]     gate_load_active,
    output logic [15:0]             gate_load_ramp_ms,
    input  logic                    gate_load_done,
    input  logic [1:0]              gate_load_result,
    // Safety clock side.
    input  logic                    mute_fb,
    input  logic                    fb_valid,
    output logic                    gate_mute_ack,
    output logic                    gate_clear_req,
    output logic [12:0]             gate_clear_bits,
    output logic [31:0]             gate_clear_event,
    input  logic                    gate_clear_done,
    input  logic [1:0]              gate_clear_result,
    input  logic [12:0]             gate_fault_latched
);
    // ------------------------------------------------------------------------------------------------ requests
    logic ceiling_toggle, level_toggle, clear_toggle;
    always_ff @(posedge bus_clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            ceiling_toggle <= 1'b0;
            level_toggle <= 1'b0;
            clear_toggle <= 1'b0;
        end else begin
            if (ceiling_go) ceiling_toggle <= ~ceiling_toggle;
            if (level_go) level_toggle <= ~level_toggle;
            if (clear_go) clear_toggle <= ~clear_toggle;
        end
    end

    // ------------------------------------------------------------------------------------------------ ceiling and level
    logic [2:0] ceiling_sync, level_sync;
    wire        ceiling_pulse = ceiling_sync[2] ^ ceiling_sync[1];
    wire        level_pulse = level_sync[2] ^ level_sync[1];
    logic       ceiling_pending, level_pending, ceiling_ack, level_ack, from_port;

    logic [31:0]            applied_sum, asked_sum;
    logic [CHANNELS*32-1:0] applied_gain, asked_gain;
    logic [CHANNELS-1:0]    applied_active, asked_active;

    assign gate_ceiling_req = port_ceiling_req | ceiling_pulse;
    assign gate_ceiling_value = ceiling_pulse ? ceiling_value : port_ceiling_value;

    always @* begin
        gate_load_req = port_load_req | level_pulse;
        gate_load_sum = port_load_sum;
        gate_load_gain = port_load_gain;
        gate_load_active = port_load_active;
        gate_load_ramp_ms = 16'd0;                     // the plain load port applies at once
        if (level_pulse && !port_load_req) begin
            gate_load_ramp_ms = level_ramp_ms;
            gate_load_sum = level_channel == 8'd255 ? level_gain : applied_sum;
            gate_load_gain = applied_gain;
            gate_load_active = applied_active;
            for (int c = 0; c < CHANNELS; c = c + 1)
                if (level_channel == 8'(c)) gate_load_gain[c*32 +: 32] = level_gain;
        end
    end

    always_ff @(posedge clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            ceiling_sync <= 3'b000;
            level_sync <= 3'b000;
            ceiling_pending <= 1'b0;
            level_pending <= 1'b0;
            ceiling_ack <= 1'b0;
            level_ack <= 1'b0;
            from_port <= 1'b0;
            ceiling_result <= 2'd0;
            ceiling_stored <= 32'd0;
            level_result <= 2'd0;
            applied_sum <= 32'd0;
            applied_gain <= '0;
            applied_active <= '0;
            asked_sum <= 32'd0;
            asked_gain <= '0;
            asked_active <= '0;
            committed_sum <= 32'd0;
            committed_gain <= '0;
            committed_active <= '0;
        end else begin
            ceiling_sync <= {ceiling_sync[1:0], ceiling_toggle};
            level_sync <= {level_sync[1:0], level_toggle};
            if (ceiling_pulse) ceiling_pending <= 1'b1;
            if (level_pulse) level_pending <= 1'b1;
            if (gate_load_req) begin
                from_port <= port_load_req;
                asked_sum <= gate_load_sum;
                asked_gain <= gate_load_gain;
                asked_active <= gate_load_active;
            end
            if (gate_load_done && gate_load_result == 2'd0) begin
                applied_sum <= asked_sum;
                applied_gain <= asked_gain;
                applied_active <= asked_active;
                if (from_port) begin
                    committed_sum <= asked_sum;
                    committed_gain <= asked_gain;
                    committed_active <= asked_active;
                end
            end
            if (ceiling_pending && gate_ceiling_done) begin
                ceiling_pending <= 1'b0;
                ceiling_result <= gate_ceiling_result;
                ceiling_stored <= gate_ceiling;
                ceiling_ack <= ~ceiling_ack;
            end else if (!ceiling_pending) begin
                ceiling_stored <= gate_ceiling;
            end
            if (level_pending && gate_load_done) begin
                level_pending <= 1'b0;
                level_result <= gate_load_result;
                level_ack <= ~level_ack;
            end
        end
    end

    // ------------------------------------------------------------------------------------------------ fault clear
    logic [2:0] clear_sync;
    logic [1:0] silent_sync;
    logic [4:0] step;
    logic       clear_ack, waiting;

    assign gate_mute_ack = step >= 5'd1 && step <= 5'd8;
    assign gate_clear_req = step == 5'd20;
    assign gate_clear_bits = clear_bits[12:0];
    assign gate_clear_event = clear_event;

    always_ff @(posedge safe_clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            clear_sync <= 3'b000;
            silent_sync <= 2'b00;
            step <= 5'd0;
            clear_ack <= 1'b0;
            waiting <= 1'b0;
            clear_result <= 2'd0;
            clear_muted <= 1'b0;
            clear_left <= 13'd0;
        end else begin
            clear_sync <= {clear_sync[1:0], clear_toggle};
            silent_sync <= {silent_sync[0], mute_fb & fb_valid};
            if (step == 5'd0) begin
                if (clear_sync[2] ^ clear_sync[1]) step <= 5'd1;
            end else if (step != 5'd21) begin
                step <= step + 5'd1;
            end else if (!waiting) begin
                if (gate_clear_done) begin
                    clear_result <= gate_clear_result;
                    clear_muted <= silent_sync[1];
                    waiting <= 1'b1;
                end
            end else begin
                clear_left <= gate_fault_latched;    // one clock after the answer: what was cleared is gone
                clear_ack <= ~clear_ack;
                waiting <= 1'b0;
                step <= 5'd0;
            end
        end
    end

    // ------------------------------------------------------------------------------------------------ answers
    logic [2:0] ceiling_back, level_back, clear_back;
    always_ff @(posedge bus_clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            ceiling_back <= 3'b000;
            level_back <= 3'b000;
            clear_back <= 3'b000;
        end else begin
            ceiling_back <= {ceiling_back[1:0], ceiling_ack};
            level_back <= {level_back[1:0], level_ack};
            clear_back <= {clear_back[1:0], clear_ack};
        end
    end
    assign ceiling_answer = ceiling_back[2] ^ ceiling_back[1];
    assign level_answer = level_back[2] ^ level_back[1];
    assign clear_answer = clear_back[2] ^ clear_back[1];
endmodule
