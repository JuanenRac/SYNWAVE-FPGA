// =============================================================================
// SYNWAVE - rtl/synwave_rescue_top.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The rescue image: the control register bank, the frame mailboxes, the loader of a work image and the RF outputs held
// inhibited. It has no signal path, so nothing in it can emit. Its identity is given at build time, like that of a work
// image; the host reads it to know which of the two it is talking to. A frame that asks for configuration, arming or any
// other order is answered NOT_READY; a session can be opened, the state read (never past DISCOVERY) and a DISARM is
// acknowledged. Going back to it from a hung image is a power cycle ordered outside the FPGA. Simulation only: no PCIe
// endpoint, no pins, not synthesised or timed, nothing has run on hardware.
module synwave_rescue_top
    import synwave_frame_pkg::*;
#(
    parameter logic [31:0] FPGA_BUILD_ID  = 32'h0000_0000,
    parameter logic [31:0] CAPABILITIES   = 32'h0000_0000,
    parameter int          MAX_BYTES      = 9_730_652,
    parameter int          TIMEOUT_CYCLES = 0,
    parameter int          MAIL_WORDS     = 1040,
    parameter int          MAIL_ADDR_W    = 11,
    parameter int          MAIL_LENGTH    = 'h500,
    parameter int          MAIL_DOORBELL  = 'h501
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [63:0] boot_id,
    // Inbound mailbox, written by the host, and outbound mailbox, read by it.
    input  logic                   in_w_en,
    input  logic [MAIL_ADDR_W-1:0] in_w_addr,
    input  logic [31:0]            in_w_data,
    output logic                   in_full,
    input  logic [MAIL_ADDR_W-1:0] out_r_addr,
    output logic [31:0]            out_r_data,
    input  logic                   out_r_free,
    output logic                   out_full,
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

    // ------------------------------------------------------------------------------------------------ frames
    logic [MAIL_ADDR_W-1:0] rx_addr, w_addr;
    logic [31:0]            rx_data, w_data, frames_sent;
    logic                   rx_free, rx_session, session_seen, w_en, reply_taken, acting;
    logic                   msg_valid;
    logic [15:0]            msg_refusal, msg_type;
    logic [31:0]            msg_sequence, msg_transaction, msg_generation;
    logic [63:0]            msg_boot;
    logic [127:0]           msg_words;

    synwave_mailbox #(
        .WORDS(MAIL_WORDS), .ADDR_W(MAIL_ADDR_W), .MIN_BYTES(4), .A_LENGTH(MAIL_LENGTH), .A_DOORBELL(MAIL_DOORBELL),
        .A_COUNT(MAIL_DOORBELL + 1), .A_REFUSED(MAIL_DOORBELL + 2)
    ) inbound (
        .clk(clk), .rst_n(rst_n), .w_en(in_w_en), .w_addr(in_w_addr), .w_data(in_w_data), .w_strb(4'hF),
        .r_addr(rx_addr), .r_data(rx_data), .r_free(rx_free), .full(in_full)
    );

    synwave_host_rx #(.ADDR_W(MAIL_ADDR_W), .A_LENGTH(MAIL_LENGTH)) receiver (
        .clk(clk), .rst_n(rst_n), .full(in_full), .r_addr(rx_addr), .r_data(rx_data), .r_free(rx_free),
        .msg_valid(msg_valid), .msg_refusal(msg_refusal), .msg_type(msg_type), .msg_sequence(msg_sequence),
        .msg_transaction(msg_transaction), .msg_boot(msg_boot), .msg_generation(msg_generation), .msg_words(msg_words),
        .engine_acting(acting), .disarm(), .session_start(rx_session), .frames_ok(), .frames_refused(),
        .frames_unhandled(), .last_result()
    );

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            session_seen <= 1'b0;
            frames_sent <= 32'd0;
        end else begin
            if (rx_session) session_seen <= 1'b1;
            if (reply_taken) frames_sent <= frames_sent + 32'd1;
        end
    end

    // The inhibit reason told in STATUS_REPLY: not armed, no clock of samples and no permission.
    synwave_msg_engine #(
        .ADDR_W(MAIL_ADDR_W), .A_LENGTH(MAIL_LENGTH), .A_DOORBELL(MAIL_DOORBELL), .RESCUE(1)
    ) engine (
        .clk(clk), .rst_n(rst_n), .engine_enable(1'b0), .msg_valid(msg_valid), .msg_refusal(msg_refusal),
        .msg_type(msg_type), .msg_sequence(msg_sequence), .msg_transaction(msg_transaction), .msg_boot(msg_boot),
        .msg_generation(msg_generation), .msg_words(msg_words), .acting(acting), .boot_id(boot_id),
        .generation(32'd0), .armed_state(1'b0), .tx_enable(1'b0), .inhibit_reason(32'h0000_0085), .over_ceiling(1'b0),
        .muted(1'b0), .fault_latched(13'd0), .uptime_s(32'd0), .arm_order(), .tx_order(), .ceiling_go(),
        .ceiling_value(), .ceiling_answer(1'b0), .ceiling_result(2'd0), .ceiling_stored(32'd0), .level_go(),
        .level_channel(), .level_gain(), .level_ramp_ms(), .level_answer(1'b0), .level_result(2'd0),
        .committed_sum(32'd0), .committed_gain('0), .committed_active('0), .clear_go(), .clear_bits(),
        .clear_event(), .clear_answer(1'b0), .clear_result(2'd0), .clear_muted(1'b0), .clear_left(13'd0),
        .full(out_full), .others_want(1'b0), .owning(), .w_en(w_en), .w_addr(w_addr), .w_data(w_data),
        .sequence_next(frames_sent + 32'd1), .sequence_taken(reply_taken), .replies_dropped()
    );

    synwave_mailbox #(
        .WORDS(MAIL_WORDS), .ADDR_W(MAIL_ADDR_W), .MIN_BYTES(4), .A_LENGTH(MAIL_LENGTH), .A_DOORBELL(MAIL_DOORBELL),
        .A_COUNT(MAIL_DOORBELL + 1), .A_REFUSED(MAIL_DOORBELL + 2)
    ) outbound (
        .clk(clk), .rst_n(rst_n), .w_en(w_en), .w_addr(w_addr), .w_data(w_data), .w_strb(4'hF), .r_addr(out_r_addr),
        .r_data(out_r_data), .r_free(out_r_free), .full(out_full)
    );

    // ------------------------------------------------------------------------------------------------ registers
    synwave_swctrl_regs #(.FPGA_BUILD_ID(FPGA_BUILD_ID), .CAPABILITIES(CAPABILITIES)) control (
        .s_axi_aclk(clk), .s_axi_aresetn(rst_n), .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready), .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready), .s_axi_bresp(s_axi_bresp),
        .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready), .s_axi_araddr(s_axi_araddr),
        .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready), .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(s_axi_rresp), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready), .fpga_ready(1'b1),
        .host_seen(session_seen), .clock_lock(1'b0), .dac_ready(1'b0), .fault_active(1'b0), .heartbeat_value()
    );

    synwave_bitstream_loader #(.MAX_BYTES(MAX_BYTES), .TIMEOUT_CYCLES(TIMEOUT_CYCLES)) loader (
        .clk(clk), .rst_n(rst_n), .rf_inhibited(~tx_enable & ~rf_request), .wr_en(load_wr_en), .wr_addr(load_wr_addr),
        .wr_data(load_wr_data), .rd_addr(load_rd_addr), .rd_data(load_rd_data), .cfg_start(cfg_start),
        .cfg_abort(cfg_abort), .cfg_valid(cfg_valid), .cfg_data(cfg_data), .cfg_ready(cfg_ready), .image_ok(image_ok)
    );
endmodule
