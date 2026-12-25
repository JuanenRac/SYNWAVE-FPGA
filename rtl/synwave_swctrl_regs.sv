// =============================================================================
// SYNWAVE - rtl/synwave_swctrl_regs.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Control register bank behind AXI4-Lite. There is no transmit control here: the RF state always reads disarmed, the
// mute status bit always reads 1 and no write arms or unmutes. Only the host heartbeat is stored and the sticky fault is
// cleared by writing 1. A write
// that changes nothing leaves its cause in LAST_REJECT (1 unaligned, 2 outside the map, 3 read only) and is still answered
// OKAY. `heartbeat_value` is what was stored, for a watch in the safety clock. Offsets, identity, version and bit positions are parameters: the defaults are invented examples,
// and a unit gives its own at build time from a private file. Write data and strobes are taken at the W handshake, so AW
// and W may arrive in any order. Each status input has its own two flip-flops: the bits are independent.
// Not a PCIe endpoint; checked in simulation only.
module synwave_swctrl_regs #(
    parameter logic [31:0] FPGA_BUILD_ID  = 32'h0000_0000,
    parameter logic [31:0] CAPABILITIES   = 32'h0000_0000,
    parameter logic [31:0] ID_MAGIC       = 32'h4558_414D,
    parameter logic [31:0] ABI_VERSION    = 32'h0000_00EE,
    parameter logic [11:0] A_ID           = 12'h900,
    parameter logic [11:0] A_ABI          = 12'h904,
    parameter logic [11:0] A_BUILD        = 12'h908,
    parameter logic [11:0] A_CAPS         = 12'h90C,
    parameter logic [11:0] A_STATUS       = 12'hA20,
    parameter logic [11:0] A_FAULT        = 12'hA24,
    parameter logic [11:0] A_HEARTBEAT    = 12'hB40,
    parameter logic [11:0] A_REJECT       = 12'hB44,
    parameter int          B_FPGA_READY   = 20,
    parameter int          B_HOST_SEEN    = 21,
    parameter int          B_CLOCK_LOCK   = 22,
    parameter int          B_DAC_READY    = 23,
    parameter int          B_FAULT        = 24,
    parameter int          B_MUTED        = 26,
    parameter int          B_STICKY_FAULT = 4
) (
    input  logic        s_axi_aclk,
    input  logic        s_axi_aresetn,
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
    input  logic        fpga_ready,
    input  logic        host_seen,
    input  logic        clock_lock,
    input  logic        dac_ready,
    input  logic        fault_active,
    output logic [31:0] heartbeat_value
);
    function automatic [31:0] merge_strb(input [31:0] old_value, input [31:0] new_value, input [3:0] strobe);
        integer i;
        begin
            merge_strb = old_value;
            for (i = 0; i < 4; i = i + 1)
                if (strobe[i]) merge_strb[i*8 +: 8] = new_value[i*8 +: 8];
        end
    endfunction

    logic        aw_seen, w_seen;
    logic [11:0] awaddr_q;
    logic [31:0] wdata_q;
    logic [3:0]  wstrb_q;
    logic [31:0] heartbeat_q, fault_sticky_q, reject_q;
    assign heartbeat_value = heartbeat_q;

    wire read_only = awaddr_q == A_ID || awaddr_q == A_ABI || awaddr_q == A_BUILD || awaddr_q == A_CAPS ||
                     awaddr_q == A_STATUS || awaddr_q == A_REJECT;
    wire [31:0] reject_code = awaddr_q[1:0] != 2'd0 ? 32'd1 : read_only ? 32'd3 : 32'd2;
    // {fault_active, dac_ready, clock_lock, host_seen, fpga_ready}
    logic [4:0]  status_meta, status_sync;

    // The mute bit is always 1; there is no armed bit to set.
    logic [31:0] status_word;
    always_comb begin
        status_word = 32'd0;
        status_word[B_FPGA_READY] = status_sync[0];
        status_word[B_HOST_SEEN] = status_sync[1];
        status_word[B_CLOCK_LOCK] = status_sync[2];
        status_word[B_DAC_READY] = status_sync[3];
        status_word[B_FAULT] = status_sync[4];
        status_word[B_MUTED] = 1'b1;
    end
    wire [31:0] fault_set = {31'd0, status_sync[4]} << B_STICKY_FAULT;
    wire        write_fire = aw_seen && w_seen && !s_axi_bvalid;
    wire [31:0] fault_clear = (write_fire && awaddr_q == A_FAULT) ? merge_strb(32'd0, wdata_q, wstrb_q) : 32'd0;

    assign s_axi_awready = !aw_seen && !s_axi_bvalid;
    assign s_axi_wready = !w_seen && !s_axi_bvalid;
    assign s_axi_bresp = 2'b00;
    assign s_axi_arready = !s_axi_rvalid;
    assign s_axi_rresp = 2'b00;

    always_ff @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            aw_seen <= 1'b0;
            w_seen <= 1'b0;
            awaddr_q <= 12'd0;
            wdata_q <= 32'd0;
            wstrb_q <= 4'd0;
            heartbeat_q <= 32'd0;
            fault_sticky_q <= 32'd0;
            reject_q <= 32'd0;
            status_meta <= 5'd0;
            status_sync <= 5'd0;
            s_axi_bvalid <= 1'b0;
            s_axi_rvalid <= 1'b0;
            s_axi_rdata <= 32'd0;
        end else begin
            status_meta <= {fault_active, dac_ready, clock_lock, host_seen, fpga_ready};
            status_sync <= status_meta;
            // A fault that is still present, or arrives with the clear, wins.
            fault_sticky_q <= (fault_sticky_q & ~fault_clear) | fault_set;
            if (s_axi_awvalid && s_axi_awready) begin
                awaddr_q <= s_axi_awaddr;
                aw_seen <= 1'b1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                wdata_q <= s_axi_wdata;
                wstrb_q <= s_axi_wstrb;
                w_seen <= 1'b1;
            end
            if (write_fire) begin
                if (awaddr_q == A_HEARTBEAT) heartbeat_q <= merge_strb(heartbeat_q, wdata_q, wstrb_q);
                else if (awaddr_q != A_FAULT) reject_q <= reject_code;
                s_axi_bvalid <= 1'b1;
                aw_seen <= 1'b0;
                w_seen <= 1'b0;
            end
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
            if (s_axi_arvalid && s_axi_arready) begin
                case (s_axi_araddr)
                    A_ID: s_axi_rdata <= ID_MAGIC;
                    A_ABI: s_axi_rdata <= ABI_VERSION;
                    A_BUILD: s_axi_rdata <= FPGA_BUILD_ID;
                    A_CAPS: s_axi_rdata <= CAPABILITIES;
                    A_STATUS: s_axi_rdata <= status_word;
                    A_FAULT: s_axi_rdata <= fault_sticky_q;
                    A_HEARTBEAT: s_axi_rdata <= heartbeat_q;
                    A_REJECT: s_axi_rdata <= reject_q;
                    default: s_axi_rdata <= 32'd0; // every other address, the RF state (disarmed) among them
                endcase
                s_axi_rvalid <= 1'b1;
            end
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 1'b0;
        end
    end
endmodule
