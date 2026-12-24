// =============================================================================
// SYNWAVE - tb/synwave_level_ceiling_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

module synwave_level_ceiling_tb;
    localparam logic [31:0] HALF = 32'h8000_0000, QUARTER = 32'h4000_0000;

    logic        clk = 1'b0;
    logic        por_n = 1'b0;
    logic        set_req = 1'b0;
    logic [31:0] set_value = 32'd0;
    logic        disarmed = 1'b1;
    logic        mute_confirmed = 1'b1;
    logic [31:0] sum_gain = 32'hFFFF_FFFF;
    logic [127:0] channel_gain = '0;
    logic [3:0]  channel_active = 4'b0000;
    logic        set_done;
    logic [1:0]  set_result;
    logic [31:0] ceiling;
    logic        over;
    logic        arm_blocked;
    integer      failures = 0;

    synwave_level_ceiling #(.CHANNELS(4)) dut (.*);

    always #5 clk = ~clk;

    task automatic check(input logic ok, input string what);
        if (!ok) begin
            failures = failures + 1;
            $display("FAIL %s", what);
        end
    endtask

    task automatic ask(input logic [31:0] value);
        @(negedge clk);
        set_value = value;
        set_req = 1'b1;
        @(negedge clk);
        set_req = 1'b0;
        check(set_done, "answered");
    endtask

    initial begin
        #100000 $fatal(1, "synwave_level_ceiling_tb timed out");
    end

    initial begin
        repeat (2) @(negedge clk);
        por_n = 1'b1;
        @(negedge clk);
        check(ceiling == 0 && arm_blocked && !over, "no ceiling after power on, nothing arms");

        disarmed = 1'b0;
        ask(HALF);
        check(set_result == 2'd1 && ceiling == 0, "refused while armed");
        disarmed = 1'b1;
        mute_confirmed = 1'b0;
        ask(HALF);
        check(set_result == 2'd2 && ceiling == 0, "refused without the mute read back");
        mute_confirmed = 1'b1;
        ask(32'd0);
        check(set_result == 2'd3 && ceiling == 0, "zero refused");
        ask(HALF);
        check(set_result == 2'd0 && ceiling == HALF && !arm_blocked, "stored");

        // Two quarters under a unit sum gain sit just below a half; a third one goes past it.
        channel_gain = {4{QUARTER}};
        channel_active = 4'b0011;
        #1 check(!over && !arm_blocked, "inside the ceiling");
        channel_active = 4'b0111;
        #1 check(over && arm_blocked, "the added gains of the channels count");
        sum_gain = HALF;
        #1 check(!over, "the gain of the sum counts");
        // Every channel full: the sum must not wrap round.
        sum_gain = 32'hFFFF_FFFF;
        channel_gain = {4{32'hFFFF_FFFF}};
        channel_active = 4'b1111;
        #1 check(over && arm_blocked, "no wrap round");

        // Exactly the ceiling is allowed, one step above is not.
        channel_gain = {96'd0, HALF};
        channel_active = 4'b0001;
        sum_gain = HALF;
        ask(QUARTER);
        #1 check(!over, "exactly the ceiling");
        channel_gain = {96'd0, HALF + 32'd1};
        #1 check(over, "one step above");

        // Lowering it below what is configured is allowed; that configuration then cannot be armed.
        ask(32'd1);
        check(set_result == 2'd0 && ceiling == 32'd1 && arm_blocked, "lowered below the configuration");

        disarmed = 1'b0;
        ask(32'hFFFF_FFFF);
        check(ceiling == 32'd1, "kept against a change while armed");
        por_n = 1'b0;
        #1 check(ceiling == 0 && arm_blocked, "power on clears it");

        if (failures == 0) $display("PASS synwave_level_ceiling_tb");
        else $fatal(1, "synwave_level_ceiling_tb: %0d failures", failures);
        $finish;
    end
endmodule
