// =============================================================================
// SYNWAVE - tb/synwave_safety_latch_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The latch, its copy in the bus clock, the control register bank and the transmit guard together. All signals are
// simulated.
module synwave_safety_latch_tb;
    logic        clk = 1'b0, bus_clk = 1'b0, clock_runs = 1'b1;
    logic        cfg_rst_n = 1'b0, bus_rst_n = 1'b0;
    logic [7:0]  cause = 8'd0;
    logic [3:0]  state = 4'd9;
    logic        muted = 1'b1, clear_req = 1'b0;
    logic [7:0]  clear_bits = 8'd0;
    logic [31:0] clear_event = 32'd0;
    logic        clear_done, safe_ok, summary, first_valid;
    logic [1:0]  clear_result;
    logic [7:0]  latched;
    logic [31:0] event_count;
    logic [4:0]  first_cause;
    logic [3:0]  first_state;
    logic [47:0] first_cycles, kept_cycles;
    logic [7:0]  view_latched;
    logic [4:0]  view_first;
    logic        view_valid;

    logic        armed = 1'b0, tx_cmd = 1'b0;
    logic        tx_enable;

    logic [11:0] araddr = 12'd0;
    logic        arvalid = 1'b0, rready = 1'b0, awvalid = 1'b0, wvalid = 1'b0;
    logic [11:0] awaddr = 12'd0;
    logic [31:0] wdata = 32'd0;
    logic [31:0] rdata, value;
    logic        arready, rvalid, awready, wready, bvalid;
    logic [1:0]  bresp, rresp;
    integer      i;

    always #2.5 if (clock_runs) clk = ~clk;
    always #8 bus_clk = ~bus_clk;

    synwave_safety_latch #(.N_CAUSES(8)) dut (
        .clk(clk), .cfg_rst_n(cfg_rst_n), .cause(cause), .state(state), .muted(muted), .clear_req(clear_req),
        .clear_bits(clear_bits), .clear_event(clear_event), .clear_done(clear_done), .clear_result(clear_result),
        .safe_ok(safe_ok), .summary(summary), .latched(latched), .event_count(event_count), .first_valid(first_valid),
        .first_cause(first_cause), .first_state(first_state), .first_cycles(first_cycles)
    );

    synwave_fault_view #(.WIDTH(13)) view (
        .safe_clk(clk), .cfg_rst_n(cfg_rst_n), .safe_word({latched, first_cause}), .bus_clk(bus_clk),
        .bus_rst_n(bus_rst_n), .bus_word({view_latched, view_first}), .valid(view_valid)
    );

    synwave_swctrl_regs regs (
        .s_axi_aclk(bus_clk), .s_axi_aresetn(bus_rst_n), .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid),
        .s_axi_awready(awready), .s_axi_wdata(wdata), .s_axi_wstrb(4'hF), .s_axi_wvalid(wvalid),
        .s_axi_wready(wready), .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(1'b1), .s_axi_araddr(araddr),
        .s_axi_arvalid(arvalid), .s_axi_arready(arready), .s_axi_rdata(rdata), .s_axi_rresp(rresp),
        .s_axi_rvalid(rvalid), .s_axi_rready(rready), .fpga_ready(1'b1), .host_seen(1'b1), .clock_lock(1'b1),
        .dac_ready(1'b1), .fault_active(summary)
    );

    synwave_tx_guard guard (
        .clk(clk), .rst_n(cfg_rst_n), .armed(armed), .tx_cmd(tx_cmd), .interlock_closed(safe_ok), .clock_locked(1'b1),
        .tx_enable(tx_enable)
    );

    task automatic cycles(input integer n);
        repeat (n) @(negedge clk);
    endtask

    task automatic settle;
        repeat (12) @(negedge bus_clk);
        cycles(4);
    endtask

    task automatic check(input logic condition, input string what);
        if (condition !== 1'b1) $fatal(1, "%s", what);
    endtask

    task automatic read_register(input logic [11:0] address);
        @(negedge bus_clk);
        araddr = address;
        arvalid = 1'b1;
        @(negedge bus_clk);
        arvalid = 1'b0;
        while (rvalid !== 1'b1) @(negedge bus_clk);
        value = rdata;
        rready = 1'b1;
        @(negedge bus_clk);
        rready = 1'b0;
    endtask

    task automatic clear_sticky_copy;
        @(negedge bus_clk);
        awaddr = 12'hA24;
        awvalid = 1'b1;
        wdata = 32'h0000_0010;
        wvalid = 1'b1;
        @(negedge bus_clk);
        awvalid = 1'b0;
        wvalid = 1'b0;
        while (bvalid !== 1'b1) @(negedge bus_clk);
        @(negedge bus_clk);
    endtask

    task automatic clear(input logic [7:0] bits, input logic [31:0] event_seen, input logic [1:0] expected);
        cycles(1);
        clear_bits = bits;
        clear_event = event_seen;
        clear_req = 1'b1;
        cycles(1);
        clear_req = 1'b0;
        check(clear_done === 1'b1, "the clear request is answered");
        if (clear_result !== expected) $fatal(1, "clear result %0d, expected %0d", clear_result, expected);
        cycles(2);
    endtask

    task automatic transmit;
        armed = 1'b0;
        tx_cmd = 1'b0;
        cycles(4);
        armed = 1'b1;
        cycles(8);
        tx_cmd = 1'b1;
        cycles(5);
        check(tx_enable, "fresh arm and command");
    endtask

    // One period long, between two falling edges.
    task automatic pulse(input logic [7:0] bits);
        cycles(1);
        cause = bits;
        cycles(1);
        cause = 8'd0;
        cycles(4);
    endtask

    // A bench that waits for something that never comes fails instead of hanging.
    initial begin
        #2_000_000 $fatal(1, "synwave_safety_latch_tb did not finish");
    end

    initial begin
        cycles(2);
        check(!safe_ok && !tx_enable, "nothing is allowed during configuration");
        cfg_rst_n = 1'b1;
        bus_rst_n = 1'b1;
        settle;
        check(safe_ok && latched == 0 && !tx_enable, "clear after configuration, RF off");

        for (i = 0; i < 8; i = i + 1) begin
            transmit;
            pulse(8'd1 << i);
            check(latched === (8'd1 << i) && first_valid && first_cause == i && first_state == 4'd9, "pulse latched");
            check(!tx_enable && !safe_ok, "silent after a pulse");
            settle;
            read_register(12'hA24);
            check(value == 32'h10 && view_valid && view_latched === (8'd1 << i) && view_first == i, "seen on the bus");
            kept_cycles = first_cycles;

            // A bus reset keeps the cause, the first fault and its time; the copies are rebuilt.
            bus_rst_n = 1'b0;
            repeat (4) @(negedge bus_clk);
            check(!view_valid, "the copy is empty during the bus reset");
            check(latched === (8'd1 << i) && first_cycles == kept_cycles && !safe_ok, "bus reset keeps the fault");
            bus_rst_n = 1'b1;
            settle;
            read_register(12'hA24);
            check(value == 32'h10 && view_valid && view_latched === (8'd1 << i) && view_first == i, "rebuilt");

            // Writing 1 to the sticky copy does not clear the latch, and the copy comes back.
            clear_sticky_copy;
            settle;
            read_register(12'hA24);
            check(value == 32'h10 && latched === (8'd1 << i), "the register write does not clear the latch");

            clear(8'd1 << i, event_count, 2'd0);
            check(latched == 0 && !first_valid && safe_ok, "cleared by the acknowledged request");
            check(!tx_enable, "clearing never arms or transmits");
            cycles(10);
            check(!tx_enable, "still off with arm and command up");
        end

        // Two in the same cycle: both latched, the lower number is the first. A later one does not replace it.
        pulse(8'b0010_0100);
        check(latched === 8'b0010_0100 && first_cause == 5'd2, "two at once");
        kept_cycles = first_cycles;
        state = 4'd11;
        pulse(8'b0000_0001);
        check(latched === 8'b0010_0101 && first_cause == 5'd2 && first_state == 4'd9 && first_cycles == kept_cycles,
              "the first fault stays");

        clear(8'b0010_0100, event_count, 2'd2);       // a fault the operator has not seen
        clear(8'b0010_0101, event_count - 1, 2'd2);   // an old event number
        muted = 1'b0;
        clear(8'b0010_0101, event_count, 2'd1);       // no mute read back
        muted = 1'b1;
        cause = 8'b0000_0001;
        cycles(4);
        clear(8'b0010_0101, event_count, 2'd3);       // still present
        check(latched === 8'b0010_0101, "a refused request clears nothing");
        cause = 8'd0;
        cycles(4);
        clear(8'hFF, event_count, 2'd0);
        check(latched == 0, "cleared");
        clear(8'hFF, event_count, 2'd1);              // nothing to clear

        // With the safety clock stopped a cause still takes the permission away.
        transmit;
        clock_runs = 1'b0;
        #20 cause = 8'b0001_0000;
        #1 check(!safe_ok && !tx_enable, "silent without the clock");
        clock_runs = 1'b1;
        cycles(6);
        cause = 8'd0;
        cycles(6);
        check(latched === 8'b0001_0000 && !tx_enable, "and latched once the clock is back");

        // Only the configuration of the FPGA empties the latch.
        cfg_rst_n = 1'b0;
        cycles(2);
        check(latched == 0 && !safe_ok && !tx_enable, "configuration");

        $display("PASS synwave_safety_latch_tb");
        $finish;
    end
endmodule
