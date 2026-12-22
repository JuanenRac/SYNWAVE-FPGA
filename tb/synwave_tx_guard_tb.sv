// =============================================================================
// SYNWAVE - tb/synwave_tx_guard_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

module synwave_tx_guard_tb;
    logic clk = 1'b0;
    logic clock_runs = 1'b1;
    logic rst_n = 1'b0;
    logic armed = 1'b0;
    logic tx_cmd = 1'b0;
    logic interlock_closed = 1'b0;
    logic clock_locked = 1'b0;
    logic tx_enable;

    synwave_tx_guard dut (.clk(clk), .rst_n(rst_n), .armed(armed), .tx_cmd(tx_cmd), .interlock_closed(interlock_closed), .clock_locked(clock_locked), .tx_enable(tx_enable));

    always #5 if (clock_runs) clk = ~clk;

    task check(input logic expected, input string what);
        if (tx_enable !== expected) $fatal(1, "%s: tx_enable is %b", what, tx_enable);
    endtask

    // Inputs change between rising edges.
    task cycles(input int count);
        repeat (count) @(negedge clk);
    endtask

    // A full arm sequence: both requests down long enough to be seen, then armed up. Armed is still muted.
    task arm_only;
        tx_cmd = 1'b0;
        armed = 1'b0;
        cycles(4);
        armed = 1'b1;
        cycles(8);
        check(1'b0, "armed is muted");
    endtask

    // Arm, then the separate command.
    task arm_again;
        arm_only;
        tx_cmd = 1'b1;
        cycles(5);
    endtask

    initial begin
        armed = 1'b1;
        tx_cmd = 1'b1;
        interlock_closed = 1'b1;
        clock_locked = 1'b1;
        #12 check(1'b0, "in reset");

        cycles(1);
        rst_n = 1'b1;
        cycles(10);
        check(1'b0, "arm request and command already high out of reset");
        tx_cmd = 1'b0;
        cycles(4);
        tx_cmd = 1'b1;
        cycles(6);
        check(1'b0, "a command without a fresh arm");

        // Arming with the command already high does not transmit, and neither does raising both together.
        armed = 1'b0;
        cycles(4);
        armed = 1'b1;
        cycles(10);
        check(1'b0, "armed with the command already high");
        armed = 1'b0;
        tx_cmd = 1'b0;
        cycles(4);
        armed = 1'b1;
        tx_cmd = 1'b1;
        cycles(10);
        check(1'b0, "arm request and command raised together");

        arm_only;
        cycles(10);
        check(1'b0, "armed stays muted without a command");
        tx_cmd = 1'b1;
        cycles(5);
        check(1'b1, "the command after arming");

        // Dropping the command mutes at once and stays armed: a new command is enough.
        tx_cmd = 1'b0;
        #1 check(1'b0, "command dropped");
        cycles(4);
        tx_cmd = 1'b1;
        cycles(5);
        check(1'b1, "a new command while still armed");
        tx_cmd = 1'b0;
        #1 tx_cmd = 1'b1;
        cycles(10);
        check(1'b0, "a command pulse too short to be seen does not transmit again");
        arm_again;
        check(1'b1, "every condition met and a fresh arm");

        interlock_closed = 1'b0;
        #1 check(1'b0, "interlock opened");
        interlock_closed = 1'b1;
        cycles(10);
        check(1'b0, "interlock closed again with the arm request still up");
        arm_again;
        check(1'b1, "fresh arm after the interlock");

        clock_locked = 1'b0;
        #1 check(1'b0, "clock lock lost");
        clock_locked = 1'b1;
        cycles(10);
        check(1'b0, "clock locked again with the arm request still up");
        arm_again;
        check(1'b1, "fresh arm after the clock lock");

        interlock_closed = 1'b0;
        #1 interlock_closed = 1'b1;
        #1 check(1'b0, "a short interlock glitch between clock edges");
        cycles(10);
        check(1'b0, "the glitch stays latched");

        // Arm toggled while a cause is present does not count.
        interlock_closed = 1'b0;
        arm_again;
        interlock_closed = 1'b1;
        cycles(10);
        check(1'b0, "arm request raised while the interlock was open");
        arm_again;
        check(1'b1, "fresh arm once the cause is gone");

        armed = 1'b0;
        #1 check(1'b0, "disarmed");
        armed = 1'b1;
        cycles(10);
        check(1'b0, "a disarm pulse too short to be seen does not rearm");
        arm_again;
        check(1'b1, "armed again");

        // With the clock stopped, every loss still drops the output and stays latched.
        clock_runs = 1'b0;
        #20 check(1'b1, "clock stopped, nothing else changed");
        clock_locked = 1'b0;
        #1 check(1'b0, "clock lock lost with the clock stopped");
        clock_locked = 1'b1;
        #1 check(1'b0, "clock lock back with the clock stopped");
        clock_runs = 1'b1;
        cycles(10);
        check(1'b0, "clock back with the arm request still up");
        arm_again;
        check(1'b1, "fresh arm after the clock stopped");

        clock_runs = 1'b0;
        #20 tx_cmd = 1'b0;
        #1 check(1'b0, "command dropped with the clock stopped");
        tx_cmd = 1'b1;
        #1 check(1'b0, "command back with the clock stopped");
        clock_runs = 1'b1;
        arm_again;
        check(1'b1, "armed and commanded again");

        clock_runs = 1'b0;
        #20 armed = 1'b0;
        #1 check(1'b0, "disarmed with the clock stopped");
        armed = 1'b1;
        #1 check(1'b0, "arm request back with the clock stopped");
        clock_runs = 1'b1;
        cycles(10);
        check(1'b0, "no rearm from a change the clock never saw");
        arm_again;
        check(1'b1, "armed once more");

        rst_n = 1'b0;
        #1 check(1'b0, "reset");
        rst_n = 1'b1;
        cycles(10);
        check(1'b0, "reset released with the arm request and command still up");
        arm_again;
        check(1'b1, "fresh arm and command after reset");

        $display("synwave_tx_guard: PASS");
        $finish;
    end
endmodule
