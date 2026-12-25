// =============================================================================
// SYNWAVE - tb/synwave_holdover_guard_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

module synwave_holdover_guard_tb;
    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        tick_1s = 1'b0;
    logic        reference_valid = 1'b0;
    logic        profile_dab = 1'b0;
    logic        profile_sfn = 1'b0;
    logic        load = 1'b0;
    logic [31:0] load_spent_s = 32'd0;
    logic        renew = 1'b0;
    logic        strict = 1'b1;
    logic        guard_off = 1'b0;
    logic        never_referenced;
    logic        unset_blocked;
    logic        unset_cut;
    logic        arm_blocked;
    logic        cut;
    logic [31:0] spent_s;
    integer      failures = 0;
    logic        bare_blocked;
    logic        bare_cut;

    synwave_holdover_guard bare (
        .clk(clk),
        .rst_n(rst_n),
        .tick_1s(tick_1s),
        .reference_valid(1'b1),
        .profile_dab(1'b0),
        .profile_sfn(1'b0),
        .load(1'b0),
        .load_spent_s(32'd0),
        .renew(1'b0),
        .strict(1'b1),
        .guard_off(1'b0),
        .never_referenced(),
        .arm_blocked(bare_blocked),
        .cut(bare_cut),
        .spent_s()
    );

    synwave_holdover_guard #(.FM_LIMIT_S(23), .DAB_LIMIT_S(11), .GRACE_S(2), .RECOVER_S(13)) dut (
        .clk(clk),
        .rst_n(rst_n),
        .tick_1s(tick_1s),
        .reference_valid(reference_valid),
        .profile_dab(profile_dab),
        .profile_sfn(profile_sfn),
        .load(load),
        .load_spent_s(load_spent_s),
        .renew(renew),
        .strict(strict),
        .guard_off(guard_off),
        .never_referenced(never_referenced),
        .arm_blocked(arm_blocked),
        .cut(cut),
        .spent_s(spent_s)
    );

    // A unit whose times are not known and that was never referenced, in the default (not strict) mode.
    synwave_holdover_guard unset (
        .clk(clk),
        .rst_n(rst_n),
        .tick_1s(tick_1s),
        .reference_valid(1'b0),
        .profile_dab(1'b1),
        .profile_sfn(1'b1),
        .load(1'b0),
        .load_spent_s(32'd0),
        .renew(1'b0),
        .strict(1'b0),
        .guard_off(1'b0),
        .never_referenced(),
        .arm_blocked(unset_blocked),
        .cut(unset_cut),
        .spent_s()
    );

    always #5 clk = ~clk;

    task automatic seconds(input integer count);
        repeat (count) begin
            @(negedge clk) tick_1s = 1'b1;
            @(negedge clk) tick_1s = 1'b0;
        end
    endtask

    task automatic check(input logic condition, input string what);
        if (condition !== 1'b1) begin
            $display("FAIL %s (spent %0d)", what, spent_s);
            failures = failures + 1;
        end
    endtask

    task automatic pulse_renew();
        @(negedge clk) renew = 1'b1;
        @(negedge clk) renew = 1'b0;
        @(negedge clk);
    endtask

    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        seconds(100);
        check(bare_blocked && bare_cut, "without its times the guard blocks and cuts, reference or not");
        check(spent_s == 32'd0 && !cut && !arm_blocked, "never had a reference, FM");
        profile_dab = 1'b1;
        #1 check(arm_blocked, "DAB is not armed without reference");
        profile_dab = 1'b0;
        profile_sfn = 1'b1;
        #1 check(arm_blocked, "nor a single-frequency network");
        profile_sfn = 1'b0;
        check(never_referenced && !unset_blocked && !unset_cut, "never referenced, not strict: nothing is blocked");
        strict = 1'b0;
        profile_dab = 1'b1;
        profile_sfn = 1'b1;
        #1 check(!arm_blocked && !cut, "DAB never referenced arms when not strict");
        profile_dab = 1'b0;
        profile_sfn = 1'b0;
        strict = 1'b1;

        reference_valid = 1'b1;
        profile_dab = 1'b1;
        seconds(2);
        check(!arm_blocked && !cut, "DAB with reference");
        reference_valid = 1'b0;
        seconds(12);
        check(spent_s == 32'd12 && !cut, "inside limit and grace");
        seconds(1);
        check(cut, "cut after limit and grace");
        pulse_renew();
        check(spent_s == 32'd13 && cut, "no renewal for DAB when strict");
        guard_off = 1'b1;
        #1 check(!cut && !arm_blocked, "the back-up can be switched off");
        guard_off = 1'b0;
        #1 check(cut, "and on again");

        // A short return does not clear the count; a held one does.
        reference_valid = 1'b1;
        seconds(2);
        check(!cut && spent_s == 32'd13, "short return");
        reference_valid = 1'b0;
        #1 check(cut, "lost again");
        reference_valid = 1'b1;
        seconds(14);
        check(spent_s == 32'd0, "held return clears");

        // A restart takes the stored count back; a load never lowers it.
        reference_valid = 1'b0;
        profile_dab = 1'b0;
        rst_n = 1'b0;
        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk) load_spent_s = 32'd29;
        load = 1'b1;
        @(negedge clk) load_spent_s = 32'd1;
        @(negedge clk) load = 1'b0;
        check(spent_s == 32'd29 && cut && arm_blocked, "stored count");
        pulse_renew();
        check(spent_s == 32'd0 && !cut && !arm_blocked, "a person renews FM");

        renew = 1'b1;
        seconds(29);
        check(cut, "a held renew renews nothing");

        // Not strict: DAB runs on its own clock until its time is used up, and may be renewed before that or after it.
        renew = 1'b0;
        strict = 1'b0;
        profile_dab = 1'b1;
        reference_valid = 1'b1;
        seconds(14);
        reference_valid = 1'b0;
        seconds(5);
        check(spent_s == 32'd5 && !cut && !arm_blocked, "DAB lost reference, time left");
        pulse_renew();
        check(spent_s == 32'd0, "renewed before it is used up");
        seconds(11);
        check(arm_blocked && !cut, "used up, inside the grace");
        seconds(2);
        check(cut, "cut after the grace");
        pulse_renew();
        check(spent_s == 32'd0 && !cut && !arm_blocked, "renewed after it is used up");

        if (failures == 0) $display("PASS synwave_holdover_guard_tb");
        else $fatal(1, "%0d failures", failures);
        $finish;
    end
endmodule
