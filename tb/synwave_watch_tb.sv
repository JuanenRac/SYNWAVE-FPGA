// =============================================================================
// SYNWAVE - tb/synwave_watch_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The edges of the heartbeat watch and of the clock watch. Every figure is invented.
module synwave_watch_tb;
    logic        clk = 1'b0, mon_clk = 1'b0, rst_n = 1'b0;
    logic        session_start = 1'b0;
    logic [31:0] value = 32'd0;
    logic        alive, zero_alive, ok, beat, zero_ok;
    realtime     half = 5.0;
    logic        runs = 1'b1;
    integer      failures = 0;

    always #2.5 clk = ~clk;
    always begin
        #(half);
        if (runs) mon_clk = ~mon_clk;
    end

    synwave_heartbeat_watch #(.LIMIT_CYCLES(10)) heart (
        .clk(clk), .rst_n(rst_n), .session_start(session_start), .value(value), .alive(alive)
    );
    synwave_heartbeat_watch factory_heart (
        .clk(clk), .rst_n(rst_n), .session_start(session_start), .value(value), .alive(zero_alive)
    );
    synwave_clock_watch #(.WINDOW_CYCLES(80), .MIN_EDGES(8), .MAX_EDGES(12)) rate (
        .mon_clk(mon_clk), .clk(clk), .rst_n(rst_n), .ok(ok), .beat(beat)
    );
    synwave_clock_watch factory_rate (.mon_clk(mon_clk), .clk(clk), .rst_n(rst_n), .ok(zero_ok), .beat());

    initial begin
        #200000 $fatal(1, "synwave_watch_tb timed out");
    end

    task automatic check(input logic good, input string what);
        if (good !== 1'b1) begin
            failures = failures + 1;
            $display("FAIL %s at %0t", what, $time);
        end
    endtask

    task automatic step(input integer n);
        repeat (n) @(negedge clk);
    endtask

    task automatic put(input logic [31:0] next);
        value = next;
        step(2);
    endtask

    task automatic open_session;
        session_start = 1'b1;
        step(1);
        session_start = 1'b0;
        step(1);
    endtask

    logic was;

    initial begin
        step(4);
        rst_n = 1'b1;
        put(32'd5);
        check(!alive, "a value before any session");
        open_session;
        check(!alive, "what was there when the session opened");
        put(32'd0);
        check(!alive, "zero is not a first value");
        put(32'd3);
        check(alive, "the first value after the session");
        step(6);
        check(alive, "inside the limit");
        step(4);
        check(!alive, "after the limit");
        put(32'd3);
        check(!alive, "a repeated value");
        put(32'd2);
        check(!alive, "an older value");
        put(32'h8000_0003);
        check(!alive, "half the range ahead is older");
        put(32'd4);
        check(alive, "a later value");
        put(32'h7FFF_FFF0);
        put(32'hFFFF_FFE0);
        put(32'd1);
        check(alive, "the count wraps round");
        open_session;
        check(!alive, "a new session starts again");
        check(!zero_alive, "no limit, never alive");

        step(400);
        check(ok, "a clock at its rate");
        was = beat;
        step(80);
        check(beat != was, "the beat changes each good window");
        check(!zero_ok, "no window, never ok");
        runs = 1'b0;
        step(170);
        check(!ok, "stopped within two windows");
        was = beat;
        step(200);
        check(beat == was, "no beat for a stopped clock");
        runs = 1'b1;
        step(200);
        check(ok, "running again");
        half = 9.0;
        step(250);
        check(!ok, "a slow clock");
        half = 3.0;
        step(250);
        check(!ok, "a fast clock");
        half = 5.0;
        step(250);
        check(ok, "back at its rate");
        rst_n = 1'b0;
        #1 check(!ok && !alive, "reset");

        if (failures == 0) $display("PASS synwave_watch_tb");
        else $fatal(1, "synwave_watch_tb: %0d failures", failures);
        $finish;
    end
endmodule
