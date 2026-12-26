// =============================================================================
// SYNWAVE - rtl/synwave_rf_gate.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The way out of the signal with its guards joined: the ceiling of the digital level, the transmit guard, the watches of
// the host and of the clock, the fault latch and the sum of carriers. Without permission to emit, or above the ceiling,
// the samples are zero and `tx_enable` is low.
//
// Permission is the sum of: `emission_permit` (off until a person switches it on), the interlock, the link, a live
// heartbeat, a clock that runs at its rate, the converter module, the temperature, no external inhibit, the reference
// where it is needed, silence that agrees with its read back, an applied level within a stored ceiling and no latched
// fault. Losing any of them drops the output at once, without waiting for the clock, and nothing comes back by itself:
// `armed` and then `tx_cmd` have to rise again. A loss while `armed` is asked for is also latched.
//
// Levels (Q0.32) are loaded with `load_req`; one that would go past the ceiling, also with the ramp where it is now, is
// refused whole and never trimmed. A load with a time (`load_ramp_ms`) takes each level that changes to its new value
// in a straight line while emitting; the check then counts, for each level, the larger of the value on the way and the
// new one. Off air, or with a time of zero, a load is applied at once. The ceiling is set only disarmed with the mute
// read back, and only a new
// configuration of the FPGA clears it. Factory values are safe: every limit at zero lets nothing out.
//
// `clk` is the clock of the samples, `safe_clk` an independent one. Simulation only: not synthesised or timed, without
// pins, and it limits the digital signal, not the power on air. It does not replace an inhibit outside the FPGA.
module synwave_rf_gate #(
    parameter int CHANNELS = 4,
    parameter int RAMP_UP = 700,
    parameter int RAMP_DOWN = 1900,
    parameter int HEARTBEAT_LIMIT = 0,        // `safe_clk` cycles
    parameter int CLOCK_WINDOW = 0,           // `safe_clk` cycles
    parameter int CLOCK_MIN_EDGES = 0,
    parameter int CLOCK_MAX_EDGES = 0,
    parameter int MUTE_DEADLINE = 0,          // `safe_clk` cycles
    parameter int BLIND_LIMIT = 0,            // `safe_clk` cycles
    parameter int CLK_PER_MS = 122_880        // `clk` cycles of one millisecond, for the time of a level change
) (
    input  logic                     clk,
    input  logic                     safe_clk,
    input  logic                     cfg_rst_n,        // configuration of the FPGA
    input  logic                     rst_n,            // reset of the host bus
    // Permission and orders.
    input  logic                     emission_permit,
    input  logic                     armed,
    input  logic                     tx_cmd,
    input  logic                     interlock_closed,
    input  logic                     clock_locked,
    input  logic                     link_up,
    input  logic                     dac_ready,
    input  logic                     temp_ok,
    input  logic                     external_inhibit,
    input  logic                     ref_missing,      // the holdover back-up takes the permission away
    input  logic                     feeding,          // samples are flowing: only then silence is judged on air
    // Heartbeat of the host, in `safe_clk`.
    input  logic                     session_start,
    input  logic [31:0]              heartbeat,
    // Read back of the mute.
    input  logic                     mute_fb,
    input  logic                     permit_fb,
    input  logic                     fb_valid,
    input  logic                     mute_ack,
    // Ceiling and level, in `clk`.
    input  logic                     ceiling_req,
    input  logic [31:0]              ceiling_value,
    output logic                     ceiling_done,
    output logic [1:0]               ceiling_result,
    output logic [31:0]              ceiling,
    input  logic                     load_req,
    input  logic [31:0]              load_sum_gain,
    input  logic [CHANNELS*32-1:0]   load_gain,
    input  logic [CHANNELS-1:0]      load_active,
    input  logic [15:0]              load_ramp_ms,     // 0 = at once
    output logic                     load_done,
    output logic [1:0]               load_result,      // 0 applied, 1 no ceiling, 2 above it
    output logic                     over_ceiling,     // what is applied goes past the ceiling
    output logic                     level_moving,     // a level is on its way to its new value
    // Signal.
    input  logic                     in_valid,
    input  logic [CHANNELS*16-1:0]   in_i,
    input  logic [CHANNELS*16-1:0]   in_q,
    output logic                     out_valid,
    output logic signed [15:0]       out_i,
    output logic signed [15:0]       out_q,
    // Faults, in `safe_clk`: the latched ones are cleared by a request that cites them.
    input  logic                     clear_req,
    input  logic [12:0]              clear_bits,
    input  logic [31:0]              clear_event,
    output logic                     clear_done,
    output logic [1:0]               clear_result,
    output logic [12:0]              fault_latched,
    output logic [31:0]              fault_events,
    output logic [4:0]               first_cause,
    // State.
    output logic                     tx_enable,
    output logic                     armed_state,
    output logic                     mute_blind,       // in `safe_clk`: the latched mute fault is a blind detector
    output logic [31:0]              inhibit_reason,
    output logic                     clock_beat
);
    localparam logic [1:0] LOAD_OK = 2'd0, LOAD_NO_CEILING = 2'd1, LOAD_ABOVE = 2'd2;
    localparam int SUM_W = 32 + $clog2(CHANNELS + 1);
    localparam int PROD_W = SUM_W + 33;

    logic        clock_good, hb_alive, silence, mismatch, blind, safe_ok, level_ok, emitting;
    logic [17:0] ramp_level;

    // ------------------------------------------------------------------------------------------------ watches
    synwave_clock_watch #(
        .WINDOW_CYCLES(CLOCK_WINDOW), .MIN_EDGES(CLOCK_MIN_EDGES), .MAX_EDGES(CLOCK_MAX_EDGES)
    ) clock_watch (.mon_clk(clk), .clk(safe_clk), .rst_n(cfg_rst_n), .ok(clock_good), .beat(clock_beat));

    synwave_heartbeat_watch #(.LIMIT_CYCLES(HEARTBEAT_LIMIT)) heartbeat_watch (
        .clk(safe_clk), .rst_n(cfg_rst_n & rst_n), .session_start(session_start), .value(heartbeat), .alive(hb_alive)
    );

    synwave_mute_check #(.DEADLINE_CYCLES(MUTE_DEADLINE), .BLIND_CYCLES(BLIND_LIMIT)) mute_check (
        .clk(safe_clk), .rst_n(cfg_rst_n), .mute_requested(~tx_enable), .mute_fb(mute_fb), .permit_fb(permit_fb),
        .fb_valid(fb_valid), .fault_ack(mute_ack), .emitting(emitting), .confirmed(silence), .mismatch(mismatch),
        .blind(blind)
    );

    // ------------------------------------------------------------------------------------------------ faults
    // Bit numbers of the causes: 1 heartbeat, 2 clock, 3 interlock, 4 converter, 5 link, 6 mute read back,
    // 10 temperature, 11 new session while armed.
    wire clock_bad = ~(clock_good & clock_locked);
    wire [12:0] cause;
    assign cause[0] = 1'b0;
    assign cause[1] = armed & ~hb_alive;
    assign cause[2] = armed & clock_bad;
    assign cause[3] = armed & ~interlock_closed;
    assign cause[4] = armed & ~dac_ready;
    assign cause[5] = armed & ~link_up;
    assign cause[6] = mismatch | blind;
    assign cause[9:7] = 3'b000;
    assign cause[10] = armed & ~temp_ok;
    assign cause[11] = armed & session_start;
    assign cause[12] = 1'b0;

    logic        summary, first_valid;
    logic [3:0]  first_state;
    logic [47:0] first_cycles;
    wire [3:0]   state_now = |fault_latched ? 4'd11 : tx_enable ? 4'd10 : armed_state ? 4'd9 : 4'd3;

    synwave_safety_latch #(.N_CAUSES(13)) latch (
        .clk(safe_clk), .cfg_rst_n(cfg_rst_n), .cause(cause), .state(state_now), .muted(silence & ~tx_enable),
        .clear_req(clear_req), .clear_bits(clear_bits), .clear_event(clear_event), .clear_done(clear_done),
        .clear_result(clear_result), .safe_ok(safe_ok), .summary(summary), .latched(fault_latched),
        .event_count(fault_events), .first_valid(first_valid), .first_cause(first_cause), .first_state(first_state),
        .first_cycles(first_cycles)
    );

    // ------------------------------------------------------------------------------------------------ permission
    wire permitted = emission_permit & interlock_closed & link_up & hb_alive & dac_ready & temp_ok &
                     ~external_inhibit & ~ref_missing & ~session_start & safe_ok & level_ok;

    synwave_tx_guard guard (
        .clk(clk), .rst_n(rst_n & cfg_rst_n), .armed(armed), .tx_cmd(tx_cmd), .interlock_closed(permitted),
        .clock_locked(~clock_bad), .tx_enable(tx_enable), .armed_state(armed_state)
    );

    // ------------------------------------------------------------------------------------------------ level
    logic [31:0]            sum_gain;
    logic [CHANNELS*32-1:0] gain;
    logic [CHANNELS-1:0]    active;
    logic [1:0]             silence_sync;
    logic                   ceiling_blocked, level_over;

    always_ff @(posedge clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) silence_sync <= 2'b00;
        else silence_sync <= {silence_sync[0], silence};
    end

    synwave_level_ceiling #(.CHANNELS(CHANNELS)) level (
        .clk(clk), .por_n(cfg_rst_n), .set_req(ceiling_req), .set_value(ceiling_value),
        .disarmed(~armed & ~armed_state), .mute_confirmed(silence_sync[1] & ~tx_enable), .sum_gain(sum_gain),
        .channel_gain(gain), .channel_active(active), .set_done(ceiling_done), .set_result(ceiling_result),
        .ceiling(ceiling), .over(level_over), .arm_blocked(ceiling_blocked)
    );

    function automatic logic [SUM_W-1:0] added(input logic [CHANNELS*32-1:0] gains, input logic [CHANNELS-1:0] on);
        added = '0;
        for (int i = 0; i < CHANNELS; i = i + 1)
            if (on[i]) added = added + SUM_W'(gains[i*32 +: 32]);
    endfunction

    // The ramp of the sum as Q0.32; 33 bits because unity does not fit in 32.
    wire [32:0]       ramp_q32 = {ramp_level, 15'd0};
    wire [PROD_W-1:0] limit = PROD_W'({ceiling, 32'd0});
    // What is on air of each level while a change is on its way, in Q0.32; the sum is the last one.
    logic [CHANNELS*17-1:0] gain_now;
    logic [16:0]            sum_now;
    logic [CHANNELS:0]      moving;
    wire                    ramped = tx_enable && load_ramp_ms != 16'd0;
    logic [CHANNELS*32-1:0] bound_gain;
    always @* begin
        for (int c = 0; c < CHANNELS; c = c + 1)
            bound_gain[c*32 +: 32] = ramped && {gain_now[c*17 +: 17], 15'd0} > load_gain[c*32 +: 32]
                                     ? {gain_now[c*17 +: 17], 15'd0} : load_gain[c*32 +: 32];
    end
    wire [31:0]       bound_sum = ramped && {sum_now, 15'd0} > load_sum_gain ? {sum_now, 15'd0} : load_sum_gain;
    wire [SUM_W-1:0]  asked_total = added(bound_gain, load_active);
    wire [SUM_W-1:0]  held_total = added(gain, active);
    wire              asked_above = (PROD_W'(asked_total) * PROD_W'(bound_sum) > limit) ||
                                    (PROD_W'(asked_total) * PROD_W'(ramp_q32) > limit);
    wire              take = load_req && ceiling != 32'd0 && !asked_above;

    genvar r;
    generate
        for (r = 0; r < CHANNELS; r = r + 1) begin : channel_ramp
            synwave_gain_ramp #(.CLK_PER_MS(CLK_PER_MS)) ramp (
                .clk(clk), .rst_n(cfg_rst_n), .snap(~tx_enable), .load(take), .value(load_gain[r*32+15 +: 17]),
                .ramp_ms(load_ramp_ms), .now(gain_now[r*17 +: 17]), .moving(moving[r])
            );
        end
    endgenerate
    synwave_gain_ramp #(.CLK_PER_MS(CLK_PER_MS)) sum_ramp (
        .clk(clk), .rst_n(cfg_rst_n), .snap(~tx_enable), .load(take), .value(load_sum_gain[31:15]),
        .ramp_ms(load_ramp_ms), .now(sum_now), .moving(moving[CHANNELS])
    );
    assign level_moving = |moving;

    assign over_ceiling = level_over || (PROD_W'(held_total) * PROD_W'(ramp_q32) > limit);

    always_ff @(posedge clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            sum_gain <= 32'd0;
            gain <= '0;
            active <= '0;
            load_done <= 1'b0;
            load_result <= LOAD_OK;
        end else begin
            load_done <= load_req;
            if (load_req) begin
                if (ceiling == 32'd0) load_result <= LOAD_NO_CEILING;
                else if (asked_above) load_result <= LOAD_ABOVE;
                else begin
                    load_result <= LOAD_OK;
                    sum_gain <= load_sum_gain;
                    gain <= load_gain;
                    active <= load_active;
                end
            end
        end
    end

    // A flip-flop, so that a comparison that is still settling does not trip the guard.
    always_ff @(posedge clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) level_ok <= 1'b0;
        else level_ok <= !ceiling_blocked && !over_ceiling;
    end

    // ------------------------------------------------------------------------------------------------ signal
    // The sum takes the upper bits of each gain, which never gives more than the value that was checked.
    logic [CHANNELS*18-1:0] sum_channels;
    logic                   any_level;
    always @* begin
        any_level = 1'b0;
        for (int c = 0; c < CHANNELS; c = c + 1) begin
            sum_channels[c*18 +: 18] = active[c] ? {1'b0, gain_now[c*17 +: 17]} : 18'd0;
            if (active[c] && gain_now[c*17 +: 17] != 17'd0) any_level = 1'b1;
        end
    end
    wire [17:0] sum_top = {1'b0, sum_now};
    wire        sum_on = tx_enable & ~over_ceiling;

    // `run` rises two clocks after the permission, as the sum asks to see it low first.
    logic [1:0] run_sync;
    always_ff @(posedge clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) run_sync <= 2'b00;
        else if (!sum_on) run_sync <= 2'b00;
        else run_sync <= {run_sync[0], 1'b1};
    end

    // The detector is not asked to hear the signal while a level is on its way.
    assign emitting = feeding && sum_on && any_level && sum_top != 18'd0 && ramp_level == sum_top && !level_moving;
    assign mute_blind = blind;

    logic [31:0] clip_count;
    synwave_carrier_sum #(.N(CHANNELS), .RAMP_UP(RAMP_UP), .RAMP_DOWN(RAMP_DOWN)) carriers (
        .clk(clk), .rst_n(cfg_rst_n), .safe_ok(sum_on), .run(run_sync[1]), .sum_gain(sum_top), .gain(sum_channels),
        .in_valid(in_valid), .in_i(in_i), .in_q(in_q), .out_valid(out_valid), .out_i(out_i), .out_q(out_q),
        .clip_count(clip_count), .ramp_level(ramp_level)
    );

    // INHIBIT_REASON: 0 not armed, 1 heartbeat, 2 clock, 3 interlock, 4 converter, 5 link, 6 latched fault,
    // 7 no permission or external inhibit, 8 reference missing, 9 too hot, 10 mute does not agree, 11 no ceiling.
    assign inhibit_reason = {20'd0, ceiling == 32'd0, mismatch | blind, ~temp_ok, ref_missing,
                             ~emission_permit | external_inhibit, |fault_latched, ~link_up, ~dac_ready,
                             ~interlock_closed, clock_bad, ~hb_alive, ~armed_state};
endmodule
