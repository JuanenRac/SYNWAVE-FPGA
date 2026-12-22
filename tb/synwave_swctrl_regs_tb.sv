// =============================================================================
// SYNWAVE - tb/synwave_swctrl_regs_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

module synwave_swctrl_regs_tb;
    logic        s_axi_aclk = 1'b0;
    logic        s_axi_aresetn = 1'b0;
    logic [11:0] s_axi_awaddr = 12'd0;
    logic        s_axi_awvalid = 1'b0;
    logic        s_axi_awready;
    logic [31:0] s_axi_wdata = 32'd0;
    logic [3:0]  s_axi_wstrb = 4'd0;
    logic        s_axi_wvalid = 1'b0;
    logic        s_axi_wready;
    logic [1:0]  s_axi_bresp;
    logic        s_axi_bvalid;
    logic        s_axi_bready = 1'b1;
    logic [11:0] s_axi_araddr = 12'd0;
    logic        s_axi_arvalid = 1'b0;
    logic        s_axi_arready;
    logic [31:0] s_axi_rdata;
    logic [1:0]  s_axi_rresp;
    logic        s_axi_rvalid;
    logic        s_axi_rready = 1'b0;
    logic        fpga_ready = 1'b0;
    logic        host_seen = 1'b0;
    logic        clock_lock = 1'b0;
    logic        dac_ready = 1'b0;
    logic        fault_active = 1'b0;
    logic [31:0] value;
    integer      failures = 0;
    integer      offset;

    synwave_swctrl_regs #(.FPGA_BUILD_ID(32'h1234_5678)) dut (
        .s_axi_aclk(s_axi_aclk),
        .s_axi_aresetn(s_axi_aresetn),
        .s_axi_awaddr(s_axi_awaddr),
        .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata),
        .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid),
        .s_axi_wready(s_axi_wready),
        .s_axi_bresp(s_axi_bresp),
        .s_axi_bvalid(s_axi_bvalid),
        .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr),
        .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid),
        .s_axi_rready(s_axi_rready),
        .fpga_ready(fpga_ready),
        .host_seen(host_seen),
        .clock_lock(clock_lock),
        .dac_ready(dac_ready),
        .fault_active(fault_active)
    );

    always #5 s_axi_aclk = ~s_axi_aclk;

    task automatic step(input integer cycles);
        repeat (cycles) @(negedge s_axi_aclk);
    endtask

    task automatic write_register(input logic [11:0] address, input logic [31:0] data, input logic [3:0] strobe);
        step(1);
        s_axi_awaddr = address;
        s_axi_awvalid = 1'b1;
        s_axi_wdata = data;
        s_axi_wstrb = strobe;
        s_axi_wvalid = 1'b1;
        step(1);
        s_axi_awvalid = 1'b0;
        s_axi_wvalid = 1'b0;
        while (s_axi_bvalid !== 1'b1) step(1);
        step(1);
    endtask

    task automatic read_register(input logic [11:0] address);
        step(1);
        s_axi_araddr = address;
        s_axi_arvalid = 1'b1;
        step(1);
        s_axi_arvalid = 1'b0;
        while (s_axi_rvalid !== 1'b1) step(1);
        value = s_axi_rdata;
        s_axi_rready = 1'b1;
        step(1);
        s_axi_rready = 1'b0;
    endtask

    task automatic expect_register(input logic [11:0] address, input logic [31:0] expected);
        read_register(address);
        if (value !== expected) begin
            $display("FAIL offset %h reads %h, expected %h", address, value, expected);
            failures = failures + 1;
        end
    endtask

    initial begin
        step(3);
        s_axi_aresetn = 1'b1;
        step(3);
        expect_register(12'h000, 32'h5359_4E57);
        expect_register(12'h004, 32'h0000_0001);
        expect_register(12'h008, 32'h1234_5678);
        expect_register(12'h010, 32'h0000_0040);
        expect_register(12'h028, 32'h0000_0000);

        // No write arms or unmutes.
        for (offset = 0; offset <= 12'h02C; offset = offset + 4) write_register(offset[11:0], 32'hFFFF_FFFF, 4'hF);
        expect_register(12'h028, 32'h0000_0000);
        expect_register(12'h010, 32'h0000_0040);
        expect_register(12'h020, 32'h0000_0000);
        expect_register(12'h000, 32'h5359_4E57);
        expect_register(12'h018, 32'hFFFF_FFFF);
        write_register(12'h018, 32'h0000_0000, 4'b0101);
        expect_register(12'h018, 32'hFF00_FF00);

        fpga_ready = 1'b1;
        host_seen = 1'b1;
        clock_lock = 1'b1;
        dac_ready = 1'b1;
        step(4);
        expect_register(12'h010, 32'h0000_004F);

        fault_active = 1'b1;
        step(4);
        expect_register(12'h014, 32'h0000_0001);
        write_register(12'h014, 32'h0000_0001, 4'hF);
        expect_register(12'h014, 32'h0000_0001);
        fault_active = 1'b0;
        step(4);
        expect_register(12'h014, 32'h0000_0001);
        write_register(12'h014, 32'h0000_0001, 4'b1110);
        expect_register(12'h014, 32'h0000_0001);
        write_register(12'h014, 32'h0000_0001, 4'hF);
        expect_register(12'h014, 32'h0000_0000);

        if (failures == 0) $display("PASS synwave_swctrl_regs_tb");
        else $fatal(1, "%0d failures", failures);
        $finish;
    end
endmodule
