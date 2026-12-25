// =============================================================================
// SYNWAVE - rtl/synwave_rescue_top.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The rescue image: the control register bank, the loader of a work image and the RF outputs held inhibited. It has no
// signal path, so nothing in it can emit. Its identity is given at build time, like that of a work image; the host reads
// it to know which of the two it is talking to. Going back to it from a hung image is a power cycle ordered outside the
// FPGA. Simulation only: no PCIe endpoint, no pins, not synthesised or timed, nothing has run on hardware.
module synwave_rescue_top #(
    parameter logic [31:0] FPGA_BUILD_ID  = 32'h0000_0000,
    parameter logic [31:0] CAPABILITIES   = 32'h0000_0000,
    parameter int          MAX_BYTES      = 9_730_652,
    parameter int          TIMEOUT_CYCLES = 0
) (
    input  logic        clk,
    input  logic        rst_n,
    // Control register bank (AXI4-Lite).
    input  logic [11:0] s_axi_awaddr,
    input  logic        s_axi_awvalid,
    output logic        s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0]  s_axi_wstrb,
    input  logic        s_axi_wvalid,
    output logic        s_axi_wready,
    output logic [1:0]  s_axi_bresp,
    output logic        s_axi_bvalid,
    input  logic        s_axi_bready,
    input  logic [11:0] s_axi_araddr,
    input  logic        s_axi_arvalid,
    output logic        s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0]  s_axi_rresp,
    output logic        s_axi_rvalid,
    input  logic        s_axi_rready,
    // Loader registers (offsets of the block at 0x1740).
    input  logic        load_wr_en,
    input  logic [7:0]  load_wr_addr,
    input  logic [31:0] load_wr_data,
    input  logic [7:0]  load_rd_addr,
    output logic [31:0] load_rd_data,
    // Configuration port.
    output logic        cfg_start,
    output logic        cfg_abort,
    output logic        cfg_valid,
    output logic [31:0] cfg_data,
    input  logic        cfg_ready,
    output logic        image_ok,
    // RF, held inhibited.
    output logic        tx_enable,
    output logic        rf_request,
    output logic signed [15:0] out_i,
    output logic signed [15:0] out_q
);
    assign tx_enable = 1'b0;
    assign rf_request = 1'b0;
    assign out_i = 16'sd0;
    assign out_q = 16'sd0;

    synwave_swctrl_regs #(.FPGA_BUILD_ID(FPGA_BUILD_ID), .CAPABILITIES(CAPABILITIES)) control (
        .s_axi_aclk(clk), .s_axi_aresetn(rst_n), .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready), .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready), .s_axi_bresp(s_axi_bresp),
        .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready), .s_axi_araddr(s_axi_araddr),
        .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready), .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(s_axi_rresp), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready), .fpga_ready(1'b1),
        .host_seen(1'b0), .clock_lock(1'b0), .dac_ready(1'b0), .fault_active(1'b0), .heartbeat_value()
    );

    synwave_bitstream_loader #(.MAX_BYTES(MAX_BYTES), .TIMEOUT_CYCLES(TIMEOUT_CYCLES)) loader (
        .clk(clk), .rst_n(rst_n), .rf_inhibited(~tx_enable & ~rf_request), .wr_en(load_wr_en), .wr_addr(load_wr_addr),
        .wr_data(load_wr_data), .rd_addr(load_rd_addr), .rd_data(load_rd_data), .cfg_start(cfg_start),
        .cfg_abort(cfg_abort), .cfg_valid(cfg_valid), .cfg_data(cfg_data), .cfg_ready(cfg_ready), .image_ok(image_ok)
    );
endmodule
