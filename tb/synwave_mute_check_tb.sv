// =============================================================================
// SYNWAVE - tb/synwave_mute_check_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

module synwave_mute_check_tb;
    localparam int DEADLINE = 8;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic mute_requested = 1'b0;
    logic mute_fb = 1'b0;
    logic permit_fb = 1'b0;
    logic fb_valid = 1'b0;
    logic fault_ack = 1'b0;
    logic confirmed;
    logic mismatch;
    integer failures = 0;
    integer reading;

    synwave_mute_check #(.DEADLINE_CYCLES(DEADLINE)) dut (
        .clk(clk),
        .rst_n(rst_n),
        .mute_requested(mute_requested),
        .mute_fb(mute_fb),
        .permit_fb(permit_fb),
        .fb_valid(fb_valid),
        .fault_ack(fault_ack),
        .emitting(1'b0),
        .confirmed(confirmed),
        .mismatch(mismatch),
        .blind()
    );

    always #5 clk = ~clk;

    task automatic step(input integer cycles);
        repeat (cycles) @(negedge clk);
    endtask

    task automatic check(input logic condition, input string what);
        if (condition !== 1'b1) begin
            $display("FAIL %s", what);
            failures = failures + 1;
        end
    endtask

    task automatic silent_mute();
        mute_requested = 1'b1;
        mute_fb = 1'b1;
        permit_fb = 1'b0;
        fb_valid = 1'b1;
    endtask

    task automatic acknowledge();
        fault_ack = 1'b0;
        step(4);
        fault_ack = 1'b1;
        step(4);
        fault_ack = 1'b0;
        step(4);
    endtask

    initial begin
        step(3);
        check(!mismatch && !confirmed, "reset");
        rst_n = 1'b1;
        silent_mute();
        step(3 * DEADLINE);
        check(confirmed && !mismatch, "agreeing readings confirm the mute");

        // No order: nothing to disagree with.
        mute_requested = 1'b0;
        mute_fb = 1'b0;
        permit_fb = 1'b1;
        step(3 * DEADLINE);
        check(!confirmed && !mismatch, "no order");

        for (reading = 0; reading < 3; reading = reading + 1) begin
            silent_mute();
            step(4);
            if (reading == 0) mute_fb = 1'b0;
            if (reading == 1) permit_fb = 1'b1;
            if (reading == 2) fb_valid = 1'b0;
            step(DEADLINE - 2);
            check(!confirmed && !mismatch, "inside the deadline");
            step(8);
            check(mismatch, "latched after the deadline");
            acknowledge();
            check(mismatch, "no clear while the readings disagree");
            silent_mute();
            step(4);
            check(mismatch, "the latch stays when the cause goes");
            acknowledge();
            check(!mismatch, "cleared by a new acknowledge");
        end

        // An acknowledge held from before does not clear.
        fault_ack = 1'b1;
        step(4);
        mute_fb = 1'b0;
        step(DEADLINE + 8);
        mute_fb = 1'b1;
        step(8);
        check(mismatch, "a held acknowledge does not clear");
        acknowledge();
        check(!mismatch, "cleared");

        if (failures == 0) $display("PASS synwave_mute_check_tb");
        else $fatal(1, "%0d failures", failures);
        $finish;
    end
endmodule
