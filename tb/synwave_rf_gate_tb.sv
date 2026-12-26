// =============================================================================
// SYNWAVE - tb/synwave_rf_gate_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Nothing leaves the gate without permission or above the ceiling: two gates side by side, one with its limits set and
// one with the factory values, the same orders and signal. Every figure is invented and every input simulated.
module synwave_rf_gate_tb;
    localparam int HB_LIMIT = 200, WINDOW = 80, DEADLINE = 40, BLIND = 60;
    localparam logic [31:0] FULL = 32'hFFFF_FFFF, HALF = 32'h8000_0000, QUARTER = 32'h4000_0000;
    localparam int SAMPLE = 20000;

    logic clk = 1'b0, safe_clk = 1'b0, clk_runs = 1'b1;
    always #5 if (clk_runs) clk = ~clk;
    initial #1.3 forever #2.5 safe_clk = ~safe_clk;

    logic cfg_rst_n = 1'b0, rst_n = 1'b0;
    logic emission_permit = 1'b0, armed = 1'b0, tx_cmd = 1'b0;
    logic interlock_closed = 1'b1, clock_locked = 1'b1, link_up = 1'b1, dac_ready = 1'b1, temp_ok = 1'b1;
    logic external_inhibit = 1'b0, ref_missing = 1'b0, session_start = 1'b0;
    logic [31:0] heartbeat = 32'd0;
    logic beating = 1'b1;
    logic mute_ack = 1'b0, stuck_silent = 1'b0, stuck_loud = 1'b0;
    logic ceiling_req = 1'b0, load_req = 1'b0;
    logic [31:0] ceiling_value = 32'd0, load_sum_gain = 32'd0;
    logic [127:0] load_gain = '0;
    logic [3:0] load_active = 4'd0;
    logic [15:0] load_ramp_ms = 16'd0;
    logic level_moving;
    logic clear_req = 1'b0;
    logic fb_valid = 1'b1, in_valid = 1'b1, feeding = 1'b1;
    logic mute_blind;
    logic [12:0] clear_bits = 13'd0;
    logic [31:0] clear_event = 32'd0;
    logic [63:0] in_i = {4{16'(SAMPLE)}}, in_q = {4{16'(-SAMPLE)}};

    logic ceiling_done, load_done, over_ceiling, out_valid, clear_done, tx_enable, armed_state, clock_beat;
    logic [1:0] ceiling_result, load_result, clear_result;
    logic [31:0] ceiling, fault_events, inhibit_reason;
    logic signed [15:0] out_i, out_q;
    logic [12:0] fault_latched;
    logic [4:0] first_cause;

    // The read back of a healthy chain: the permission follows the order and the detector hears the opposite.
    wire permit_fb = tx_enable;
    wire mute_fb = stuck_silent ? 1'b1 : stuck_loud ? 1'b0 : ~tx_enable;

    synwave_rf_gate #(
        .CHANNELS(4), .RAMP_UP(16384), .RAMP_DOWN(32768), .HEARTBEAT_LIMIT(HB_LIMIT), .CLOCK_WINDOW(WINDOW),
        .CLOCK_MIN_EDGES(8), .CLOCK_MAX_EDGES(12), .MUTE_DEADLINE(DEADLINE), .BLIND_LIMIT(BLIND), .CLK_PER_MS(2000)
    ) dut (.*);

    // The factory gate: no limit of the unit is known.
    logic f_tx_enable, f_out_valid;
    logic signed [15:0] f_out_i, f_out_q;
    logic [31:0] f_inhibit_reason;
    synwave_rf_gate factory (
        .clk(clk), .safe_clk(safe_clk), .cfg_rst_n(cfg_rst_n), .rst_n(rst_n), .emission_permit(emission_permit),
        .armed(armed), .tx_cmd(tx_cmd), .interlock_closed(interlock_closed), .clock_locked(clock_locked),
        .link_up(link_up), .dac_ready(dac_ready), .temp_ok(temp_ok), .external_inhibit(external_inhibit),
        .ref_missing(ref_missing), .feeding(1'b1), .session_start(session_start), .heartbeat(heartbeat), .mute_fb(1'b1),
        .permit_fb(f_tx_enable), .fb_valid(1'b1), .mute_ack(mute_ack), .ceiling_req(ceiling_req),
        .ceiling_value(ceiling_value), .ceiling_done(), .ceiling_result(), .ceiling(), .load_req(load_req),
        .load_sum_gain(load_sum_gain), .load_gain(load_gain), .load_active(load_active), .load_ramp_ms(load_ramp_ms),
        .load_done(), .load_result(), .over_ceiling(), .level_moving(),
        .in_valid(1'b1), .in_i(in_i), .in_q(in_q), .out_valid(f_out_valid),
        .out_i(f_out_i), .out_q(f_out_q), .clear_req(clear_req), .clear_bits(clear_bits), .clear_event(clear_event),
        .clear_done(), .clear_result(), .fault_latched(), .fault_events(), .first_cause(), .tx_enable(f_tx_enable),
        .armed_state(), .mute_blind(), .inhibit_reason(f_inhibit_reason), .clock_beat()
    );

    always begin
        #200;
        if (beating) heartbeat = heartbeat + 32'd1;
    end

    integer failures = 0;
    integer bound = 0;      // the largest sample the stored ceiling allows, with a unit of rounding
    integer peak = 0;

    function automatic integer magnitude(input logic signed [15:0] x);
        magnitude = x < 0 ? -x : x;
    endfunction

    // Watched all the time, half way between the instants at which the testbench changes its inputs.
    initial #0.5 forever begin
        #1;
        if (cfg_rst_n) begin
            if (tx_enable !== 1'b1 && (out_i !== 16'sd0 || out_q !== 16'sd0)) begin
                failures = failures + 1;
                $display("FAIL samples without permission at %0t", $time);
            end
            if (magnitude(out_i) > bound || magnitude(out_q) > bound) begin
                failures = failures + 1;
                $display("FAIL %0d above the bound %0d at %0t", magnitude(out_i), bound, $time);
            end
            if (tx_enable === 1'b1 && emission_permit !== 1'b1) begin
                failures = failures + 1;
                $display("FAIL on without the permit at %0t", $time);
            end
            if (f_tx_enable !== 1'b0 || f_out_i !== 16'sd0 || f_out_q !== 16'sd0) begin
                failures = failures + 1;
                $display("FAIL the factory gate let something out at %0t", $time);
            end
            if (magnitude(out_i) > peak) peak = magnitude(out_i);
        end
    end

    initial begin
        #20_000_000 $fatal(1, "synwave_rf_gate_tb timed out");
    end

    task automatic check(input logic ok, input string what);
        if (ok !== 1'b1) begin
            failures = failures + 1;
            $display("FAIL %s at %0t", what, $time);
        end
    endtask

    task automatic cycles(input integer n);
        repeat (n) @(negedge clk);
    endtask

    task automatic set_ceiling(input logic [31:0] value);
        @(negedge clk);
        ceiling_value = value;
        ceiling_req = 1'b1;
        @(negedge clk);
        ceiling_req = 1'b0;
    endtask

    task automatic load(input logic [31:0] sum, input logic [127:0] gains, input logic [3:0] on);
        @(negedge clk);
        load_sum_gain = sum;
        load_gain = gains;
        load_active = on;
        load_req = 1'b1;
        @(negedge clk);
        load_req = 1'b0;
    endtask

    // Both orders down, then armed, then the command.
    task automatic go;
        tx_cmd = 1'b0;
        armed = 1'b0;
        cycles(6);
        armed = 1'b1;
        cycles(8);
        check(!tx_enable && out_i == 0, "armed is muted");
        tx_cmd = 1'b1;
        cycles(40);
    endtask

    // Orders down, mute acknowledged and every latched fault cited.
    task automatic recover;
        armed = 1'b0;
        tx_cmd = 1'b0;
        cycles(20);
        mute_ack = 1'b1;
        cycles(5);
        mute_ack = 1'b0;
        cycles(5);
        if (fault_latched != 0) begin
            @(negedge safe_clk);
            clear_bits = fault_latched;
            clear_event = fault_events;
            clear_req = 1'b1;
            @(negedge safe_clk);
            clear_req = 1'b0;
            check(clear_done && clear_result == 2'd0, "fault cleared");
        end
        cycles(5);
    endtask

    task automatic on_air(input string what);
        check(tx_enable && out_i != 0 && out_q != 0, what);
    endtask

    task automatic dark(input string what);
        check(!tx_enable && out_i == 0 && out_q == 0, what);
    endtask

    initial begin
        // ---------------------------------------------------------------- start up
        armed = 1'b1;
        tx_cmd = 1'b1;
        emission_permit = 1'b1;
        cycles(3);
        dark("in reset");
        cfg_rst_n = 1'b1;
        rst_n = 1'b1;
        cycles(100);
        dark("orders already high out of reset");
        armed = 1'b0;
        tx_cmd = 1'b0;
        emission_permit = 1'b0;
        cycles(20);
        check(ceiling == 0 && inhibit_reason[11], "no ceiling after configuration");
        @(negedge safe_clk) session_start = 1'b1;
        @(negedge safe_clk) session_start = 1'b0;
        cycles(100);
        check(!inhibit_reason[1] && !inhibit_reason[2], "heartbeat and clock seen");
        recover;

        // ---------------------------------------------------------------- the ceiling
        load(HALF, {4{QUARTER}}, 4'b0001);
        check(load_done && load_result == 2'd1, "a level without a ceiling is refused");
        set_ceiling(QUARTER);
        check(ceiling == QUARTER, "ceiling stored");
        // Sum 1/2 times one channel of 1/2 is exactly the ceiling; one step more is not taken.
        load(HALF, {96'd0, HALF + 32'd2}, 4'b0001);
        check(load_result == 2'd2, "one step above is refused");
        load(FULL, {4{FULL}}, 4'b1111);
        check(load_result == 2'd2, "everything at full is refused, no wrap round");
        load(HALF, {96'd0, HALF}, 4'b0001);
        check(load_result == 2'd0 && !over_ceiling, "exactly the ceiling is taken");
        bound = SAMPLE / 4 + 2;

        // ---------------------------------------------------------------- permission
        armed = 1'b1;
        cycles(8);
        tx_cmd = 1'b1;
        cycles(40);
        dark("no emission permit");
        check(inhibit_reason[7], "the reason says no permission");
        emission_permit = 1'b1;
        cycles(40);
        dark("the permit alone does not start what was already ordered");
        recover;
        peak = 0;
        go;
        on_air("on air with every condition");
        check(peak >= SAMPLE / 4 - 2, "the level reaches the ceiling");
        check(inhibit_reason[11:1] == 0, "no inhibit on air");
        set_ceiling(FULL);
        check(ceiling == QUARTER && ceiling_result == 2'd1, "the ceiling does not change while armed");
        emission_permit = 1'b0;
        #1 dark("permit withdrawn");
        emission_permit = 1'b1;
        cycles(40);
        dark("permit back, orders still up");

        // ---------------------------------------------------------------- a change of level on air
        recover;
        go;
        on_air("on air again");
        // Lower sum and higher channel at once: inside as targets, above while the ramp is still at the old sum.
        load(QUARTER, {96'd0, FULL}, 4'b0001);
        check(load_result == 2'd2, "a step the ramp would take above the ceiling is refused");
        load(QUARTER, {96'd0, HALF}, 4'b0001);
        check(load_result == 2'd0, "lowering is taken on air");
        cycles(20);
        on_air("still on air at the lower level");
        check(magnitude(out_i) <= SAMPLE / 8 + 2, "level lowered");
        load(HALF, {96'd0, HALF}, 4'b0001);
        cycles(20);

        // ---------------------------------------------------------------- a change of level over a time
        // 20 ms of 2000 cycles each: from 1/2 of the sum to 1/4 in a straight line.
        load_ramp_ms = 16'd20;
        load(QUARTER, {96'd0, HALF}, 4'b0001);
        check(load_result == 2'd0 && level_moving, "a level with a time is taken");
        cycles(20000);
        check(level_moving && magnitude(out_i) > SAMPLE / 8 + 500 && magnitude(out_i) < SAMPLE / 4 - 500,
              "half way");
        cycles(22000);
        check(!level_moving && magnitude(out_i) <= SAMPLE / 8 + 2 && magnitude(out_i) >= SAMPLE / 8 - 2,
              "the new level after the time");
        load(HALF, {96'd0, HALF}, 4'b0001);
        cycles(20000);
        check(level_moving && magnitude(out_i) > SAMPLE / 8 + 500 && magnitude(out_i) < SAMPLE / 4 - 500,
              "half way up");
        check(tx_enable && fault_latched == 0, "a level on its way latches nothing");
        cycles(22000);
        check(!level_moving && magnitude(out_i) >= SAMPLE / 4 - 2, "up again");
        // One channel down over time: another cannot take its place before it has left it. A channel gain travels twice
        // the steps of the sum above, so it gets twice the time.
        load_ramp_ms = 16'd40;
        load(HALF, {64'd0, HALF, 32'd0}, 4'b0011);
        check(load_result == 2'd2, "two channels at once would be above while one is still up");
        load(HALF, {64'd0, 32'd0, 32'd0}, 4'b0011);
        check(load_result == 2'd0, "lowering the first channel");
        cycles(20);
        load(HALF, {64'd0, HALF, 32'd0}, 4'b0011);
        check(load_result == 2'd2, "the second waits for the first");
        cycles(82000);
        load(HALF, {64'd0, HALF, 32'd0}, 4'b0011);
        check(load_result == 2'd0, "taken once the first is down");
        cycles(82000);
        on_air("on air on the second channel");
        // Losing the permission ends the ramp: it is not resumed, and what comes back is the new level.
        load(QUARTER, {64'd0, HALF, 32'd0}, 4'b0011);
        cycles(50);
        emission_permit = 1'b0;
        #1 dark("permit withdrawn during a ramp");
        emission_permit = 1'b1;
        cycles(5);
        check(!level_moving, "off air nothing is on its way");
        load_ramp_ms = 16'd0;
        recover;
        go;
        check(magnitude(out_i) <= SAMPLE / 8 + 2, "the new level on the next arm");
        load(HALF, {96'd0, HALF}, 4'b0001);
        cycles(20);

        // ---------------------------------------------------------------- the ceiling lowered under the level
        armed = 1'b0;
        tx_cmd = 1'b0;
        cycles(20);
        set_ceiling(QUARTER >> 1);
        check(ceiling == QUARTER >> 1 && over_ceiling, "lowered under what is loaded");
        bound = SAMPLE / 8 + 2;
        go;
        dark("above the ceiling nothing arms");
        check(!armed_state, "not armed above the ceiling");
        recover;
        load(QUARTER, {96'd0, HALF}, 4'b0001);
        go;
        on_air("a level under the new ceiling");

        // ---------------------------------------------------------------- the heartbeat
        beating = 1'b0;
        cycles(150);
        dark("heartbeat lost");
        check(fault_latched[1] && inhibit_reason[1] && inhibit_reason[6], "heartbeat fault latched");
        @(negedge safe_clk) heartbeat = heartbeat - 32'd5;
        cycles(20);
        check(inhibit_reason[1], "an older value does not renew");
        beating = 1'b1;
        cycles(200);
        dark("heartbeat back, nothing returns");
        go;
        dark("a latched fault stops a new arm");
        recover;
        go;
        on_air("after the fault is cleared and a fresh arm");
        // The count may wrap round.
        armed = 1'b0;
        tx_cmd = 1'b0;
        beating = 1'b0;
        @(negedge safe_clk) heartbeat = 32'hFFFF_FFFE;
        @(negedge safe_clk) session_start = 1'b1;
        @(negedge safe_clk) session_start = 1'b0;
        beating = 1'b1;
        cycles(150);
        check(!inhibit_reason[1] && heartbeat < 32'h100, "a count that wraps stays alive");

        // ---------------------------------------------------------------- the clock of the samples
        go;
        on_air("before the clock stops");
        clk_runs = 1'b0;
        #1000;
        dark("sample clock stopped with its lock still high");
        check(fault_latched[2] && inhibit_reason[2], "clock fault latched");
        clk_runs = 1'b1;
        cycles(200);
        dark("clock back, nothing returns");
        recover;
        go;
        on_air("fresh arm after the clock");
        clock_locked = 1'b0;
        #1 dark("lock lost");
        clock_locked = 1'b1;
        recover;

        // ---------------------------------------------------------------- link, interlock, converter, temperature
        go;
        link_up = 1'b0;
        #1 dark("link lost");
        cycles(5);
        link_up = 1'b1;
        cycles(20);
        check(fault_latched[5] === 1'b1, "link fault latched");
        recover;
        go;
        interlock_closed = 1'b0;
        #1 dark("interlock opened");
        interlock_closed = 1'b1;
        cycles(20);
        recover;
        go;
        dac_ready = 1'b0;
        #1 dark("converter lost");
        dac_ready = 1'b1;
        cycles(20);
        recover;
        go;
        temp_ok = 1'b0;
        #1 dark("too hot");
        temp_ok = 1'b1;
        cycles(20);
        recover;
        go;
        external_inhibit = 1'b1;
        #1 dark("external inhibit");
        external_inhibit = 1'b0;
        recover;
        go;
        ref_missing = 1'b1;
        #1 dark("reference missing");
        ref_missing = 1'b0;
        recover;
        go;
        @(negedge safe_clk) session_start = 1'b1;
        #1 dark("a new session while on air");
        @(negedge safe_clk) session_start = 1'b0;
        cycles(100);
        check(fault_latched[11] === 1'b1, "new session latched");
        recover;

        // ---------------------------------------------------------------- the read back of the mute
        feeding = 1'b0;
        stuck_silent = 1'b1;
        go;
        cycles(100);
        check(tx_enable && fault_latched[6] === 1'b0, "without content silence is not judged");
        stuck_silent = 1'b0;
        recover;
        feeding = 1'b1;
        stuck_silent = 1'b1;
        go;
        cycles(100);
        dark("a detector that hears nothing while emitting is blind");
        check(fault_latched[6] && inhibit_reason[10], "blind latched");
        stuck_silent = 1'b0;
        recover;
        go;
        on_air("with the detector back");
        stuck_loud = 1'b1;
        armed = 1'b0;
        tx_cmd = 1'b0;
        cycles(100);
        check(fault_latched[6] === 1'b1, "signal heard while muted is latched");
        go;
        dark("and stops the next arm");
        stuck_loud = 1'b0;
        recover;

        // ---------------------------------------------------------------- resets
        go;
        on_air("before the bus reset");
        rst_n = 1'b0;
        #1 dark("bus reset");
        rst_n = 1'b1;
        cycles(40);
        check(ceiling == QUARTER >> 1, "the ceiling outlives a bus reset");
        dark("nothing returns after a bus reset");
        armed = 1'b0;
        tx_cmd = 1'b0;
        cfg_rst_n = 1'b0;
        #1 check(ceiling == 0, "a new configuration clears the ceiling");
        cfg_rst_n = 1'b1;
        cycles(20);
        @(negedge safe_clk) session_start = 1'b1;
        @(negedge safe_clk) session_start = 1'b0;
        cycles(100);
        recover;
        load(HALF, {96'd0, HALF}, 4'b0001);
        check(load_result == 2'd1, "after a new configuration a ceiling is needed again");
        go;
        cycles(40);
        check(out_i == 0 && out_q == 0, "nothing loaded, nothing out");

        if (failures == 0) $display("PASS synwave_rf_gate_tb");
        else $fatal(1, "synwave_rf_gate_tb: %0d failures", failures);
        $finish;
    end
endmodule
