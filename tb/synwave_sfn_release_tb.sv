// =============================================================================
// SYNWAVE - tb/synwave_sfn_release_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Two sites with different delays take the same targets while their 1PPS is good, jitters, repeats, moves and goes away.
// A second of 200 samples and every other figure are invented; the jitter comes from a fixed seed.
module synwave_sfn_release_tb;
    localparam int SECOND = 200;
    localparam int TOL = 2;

    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        pps = 1'b0;
    logic        rearm = 1'b0;
    logic        frame_valid = 1'b0;
    logic [63:0] target = 64'd0;
    logic        ready_a, start_a, locked_a, holdover_a, cut_a;
    logic        ready_b, start_b, locked_b, holdover_b, cut_b;
    logic        bare_locked, bare_cut, bare_start;
    logic [63:0] count_a, pps_at_a, count_b, pps_at_b;
    logic [31:0] late_a, early_a, late_b, early_b;
    logic [63:0] started_a = 64'd0;
    logic [63:0] started_b = 64'd0;
    integer      pulses_a = 0;
    integer      pulses_b = 0;
    integer      seed = 1234;
    integer      failures = 0;
    logic        pps_on = 1'b1;
    logic        glitch = 1'b0;    // an extra edge that only the near site sees

    synwave_sfn_release #(.SAMPLES_PER_SECOND(SECOND), .PPS_TOL(TOL), .LOCK_PPS(3), .HOLDOVER_S(4), .HORIZON(500)) near_site (
        .clk(clk), .rst_n(rst_n), .pps_in(pps | glitch), .rearm(rearm), .site_delay(32'd5),
        .frame_valid(frame_valid), .target_sample(target), .frame_ready(ready_a), .frame_start(start_a),
        .sample_count(count_a), .pps_sample(pps_at_a), .locked(locked_a), .holdover(holdover_a), .cut(cut_a),
        .late_frames(late_a), .early_frames(early_a)
    );

    synwave_sfn_release #(.SAMPLES_PER_SECOND(SECOND), .PPS_TOL(TOL), .LOCK_PPS(3), .HOLDOVER_S(4), .HORIZON(500)) far_site (
        .clk(clk), .rst_n(rst_n), .pps_in(pps), .rearm(rearm), .site_delay(32'd42),
        .frame_valid(frame_valid), .target_sample(target), .frame_ready(ready_b), .frame_start(start_b),
        .sample_count(count_b), .pps_sample(pps_at_b), .locked(locked_b), .holdover(holdover_b), .cut(cut_b),
        .late_frames(late_b), .early_frames(early_b)
    );

    synwave_sfn_release bare (
        .clk(clk), .rst_n(rst_n), .pps_in(pps), .rearm(rearm), .site_delay(32'd0),
        .frame_valid(frame_valid), .target_sample(target), .frame_ready(), .frame_start(bare_start),
        .sample_count(), .pps_sample(), .locked(bare_locked), .holdover(), .cut(bare_cut),
        .late_frames(), .early_frames()
    );

    always #5 clk = ~clk;

    always @(negedge clk) begin
        if (start_a) begin
            started_a = count_a;
            pulses_a = pulses_a + 1;
        end
        if (start_b) begin
            started_b = count_b;
            pulses_b = pulses_b + 1;
        end
    end

    // The reference: one pulse a second, each up to a sample early or late.
    initial begin
        integer jitter;
        integer previous;
        previous = 0;
        forever begin
            jitter = $unsigned($random(seed)) % 2;
            repeat (SECOND + jitter - previous - 4) @(negedge clk);
            previous = jitter;
            pps = pps_on;
            repeat (4) @(negedge clk);
            pps = 1'b0;
        end
    end

    task automatic check(input logic condition, input string what);
        if (condition !== 1'b1) begin
            $display("FAIL %s (sample %0d)", what, count_a);
            failures = failures + 1;
        end
    endtask

    task automatic seconds(input integer n);
        repeat (n * SECOND) @(negedge clk);
    endtask

    task automatic offer(input logic [63:0] at);
        @(negedge clk) target = at;
        frame_valid = 1'b1;
        @(negedge clk) frame_valid = 1'b0;
        @(negedge clk);
    endtask

    task automatic pulse_rearm();
        @(negedge clk) rearm = 1'b1;
        @(negedge clk) rearm = 1'b0;
        @(negedge clk);
    endtask

    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        check(cut_a && !locked_a, "cut after reset");
        pulse_rearm();
        check(cut_a, "no rearm without lock");
        seconds(6);
        check(locked_a && locked_b && !holdover_a, "locked with a jittering 1PPS");
        check(cut_a && cut_b, "the lock alone gives nothing");
        check(!bare_locked && bare_cut, "without its figures it never locks");
        pulse_rearm();
        check(!cut_a && !cut_b, "rearmed");

        offer(count_a + 100);
        seconds(1);
        check(pulses_a == 1 && pulses_b == 1, "one pulse each");
        check(started_b - started_a == 64'd37, "the delays of the sites differ by exactly their difference");
        check(started_a == target + 64'd5 + 64'd1, "released on the target plus the delay");

        offer(count_a - 100);
        check(late_a == 32'd1 && late_b == 32'd1, "a late frame is counted");
        offer(count_a + 5000);
        check(early_a == 32'd1, "a frame too far ahead is counted");
        check(ready_a && pulses_a == 1, "and neither is taken");

        // A repeated edge in the middle of a second.
        @(negedge pps) repeat (60) @(negedge clk);
        glitch = 1'b1;
        repeat (4) @(negedge clk);
        glitch = 1'b0;
        repeat (4) @(negedge clk);
        check(!locked_a && holdover_a && !cut_a, "a repeated edge takes the lock and holds over");
        check(locked_b, "the other site keeps its own");
        seconds(3);
        check(!cut_a, "inside the holdover");
        seconds(4);
        check(locked_a && !cut_a, "locked again within the holdover");

        // The reference goes away.
        pps_on = 1'b0;
        seconds(3);
        check(!locked_a && holdover_a && !cut_a, "holding over");
        offer(count_a + 50);
        seconds(1);
        check(pulses_a == 2, "a frame still leaves while holding over");
        seconds(3);
        check(cut_a && cut_b && !holdover_a, "cut at the end of the holdover");
        offer(count_a + 50);
        seconds(1);
        check(pulses_a == 2 && pulses_b == 2, "nothing leaves while cut");

        pps_on = 1'b1;
        seconds(6);
        check(locked_a && cut_a, "the return of the reference rearms nothing");
        pulse_rearm();
        check(!cut_a, "a new order does");

        rst_n = 1'b0;
        repeat (2) @(negedge clk);
        check(cut_a && !locked_a, "cut again after reset");

        if (failures == 0) $display("PASS synwave_sfn_release_tb");
        else $fatal(1, "%0d failures", failures);
        $finish;
    end
endmodule
