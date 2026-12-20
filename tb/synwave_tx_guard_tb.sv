// =============================================================================
// SYNWAVE - tb/synwave_tx_guard_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

module synwave_tx_guard_tb;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic armed = 1'b0;
    logic interlock_closed = 1'b0;
    logic clock_locked = 1'b0;
    logic tx_enable;

    synwave_tx_guard dut (.clk(clk), .rst_n(rst_n), .armed(armed), .interlock_closed(interlock_closed), .clock_locked(clock_locked), .tx_enable(tx_enable));

    always #5 clk = ~clk;

    task check(input logic expected, input string what);
        if (tx_enable !== expected) $fatal(1, "%s: tx_enable is %b", what, tx_enable);
    endtask

    initial begin
        armed = 1'b1;
        interlock_closed = 1'b1;
        clock_locked = 1'b1;
        #12 check(1'b0, "in reset");
        rst_n = 1'b1;
        #10 check(1'b1, "every condition met");
        interlock_closed = 1'b0;
        #1 check(1'b0, "interlock opened");
        interlock_closed = 1'b1;
        armed = 1'b0;
        #10 check(1'b0, "disarmed");
        armed = 1'b1;
        clock_locked = 1'b0;
        #10 check(1'b0, "clock not locked");
        $display("synwave_tx_guard: PASS");
        $finish;
    end
endmodule
