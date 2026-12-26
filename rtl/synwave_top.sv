// =============================================================================
// SYNWAVE - rtl/synwave_top.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The blocks of the safety and host path joined: control register bank, read-only registers, inbound and outbound frame
// mailboxes, message engine, DMA reader and its sample buffer, holdover back-up and emission gate. The samples of the DMA
// block feed carrier 0. Three clocks: `bus_clk` (registers, frames, DMA), `clk` (samples) and `safe_clk` (watches and
// faults). With `engine_enable` high the orders to arm, activate, change a level and clear a fault come as frames and
// the plain ports of those orders are not used; with it low, the factory state, frames can only open a session, disarm,
// read the state and set the ceiling. The plain load port stands for the committed configuration. Factory values let
// nothing out: no emission permit, no ceiling, every time of a unit at zero. Simulation only: no PCIe endpoint, no pins,
// not synthesised or timed.
module synwave_top #(
    parameter int CHANNELS        = 4,
    parameter int RAMP_UP         = 700,
    parameter int RAMP_DOWN       = 1900,
    parameter int HEARTBEAT_LIMIT = 0,      // `safe_clk` cycles
    parameter int CLOCK_WINDOW    = 0,      // `safe_clk` cycles
    parameter int CLOCK_MIN_EDGES = 0,
    parameter int CLOCK_MAX_EDGES = 0,
    parameter int MUTE_DEADLINE   = 0,      // `safe_clk` cycles
    parameter int BLIND_LIMIT     = 0,      // `safe_clk` cycles
    parameter int SAFE_PER_US     = 200,    // `safe_clk` cycles of one microsecond
    parameter int DMA_TIMEOUT     = 0,      // `bus_clk` cycles
    parameter int BLOCK_WORDS     = 1024,
    parameter int FM_LIMIT_S      = 0,
    parameter int DAB_LIMIT_S     = 0,
    parameter int GRACE_S         = 0,
    parameter int RECOVER_S       = 0,
    parameter int MEAS_CLK_HZ     = 102_400_000,
    parameter int GATE_PERIODS    = 100_000_000,
    parameter int SETTLE_CYCLES   = 20_000,
    parameter int MAIL_WORDS      = 1040,
    parameter int MAIL_ADDR_W     = 11,
    parameter int MAIL_LENGTH     = 'h500,
    parameter int MAIL_DOORBELL   = 'h501,
    parameter int BUS_PER_MS      = 125_000,  // `bus_clk` cycles of one millisecond
    parameter int ORDER_WAIT      = 1024,     // `bus_clk` cycles the guard has to answer an order
    parameter int WATCHDOG_MS     = 0,        // told to the host in HELLO_ACK
    parameter int CLK_PER_MS      = 122_880   // `clk` cycles of one millisecond, for the time of a level change
) (
    input  logic                     bus_clk,
    input  logic                     clk,
    input  logic                     safe_clk,
    input  logic                     cfg_rst_n,        // configuration of the FPGA
    input  logic                     rst_n,            // reset of the host bus
    input  logic [63:0]              boot_id,
    input  logic [31:0]              generation,
    // Control register bank (AXI4-Lite).
    input  logic [11:0]              s_axi_awaddr,
    input  logic                     s_axi_awvalid,
    output logic                     s_axi_awready,
    input  logic [31:0]              s_axi_wdata,
    input  logic [3:0]               s_axi_wstrb,
    input  logic                     s_axi_wvalid,
    output logic                     s_axi_wready,
    output logic [1:0]               s_axi_bresp,
    output logic                     s_axi_bvalid,
    input  logic                     s_axi_bready,
    input  logic [11:0]              s_axi_araddr,
    input  logic                     s_axi_arvalid,
    output logic                     s_axi_arready,
    output logic [31:0]              s_axi_rdata,
    output logic [1:0]               s_axi_rresp,
    output logic                     s_axi_rvalid,
    input  logic                     s_axi_rready,
    // Read-only registers 0x58, 0x5C, 0x68 and 0x6C.
    input  logic [11:0]              st_addr,
    output logic [31:0]              st_rdata,
    // Reference, its measurement and the holdover back-up.
    input  logic                     meas_clk,
    input  logic                     ref10m_in,
    input  logic                     pps_in,
    input  logic                     tick_1s,          // one `bus_clk` each second
    input  logic                     profile_dab,
    input  logic                     profile_sfn,
    input  logic                     holdover_strict,  // off by default
    input  logic                     holdover_off,
    input  logic                     holdover_load,
    input  logic [31:0]              holdover_load_s,
    input  logic                     holdover_renew,
    output logic [31:0]              holdover_spent_s,
    output logic                     never_referenced,
    output logic                     ref_alarm,        // no valid external reference
    // Inbound mailbox, written by the host.
    input  logic                     in_w_en,
    input  logic [MAIL_ADDR_W-1:0]   in_w_addr,
    input  logic [31:0]              in_w_data,
    output logic                     in_full,
    // Outbound mailbox, read by the host.
    input  logic [MAIL_ADDR_W-1:0]   out_r_addr,
    output logic [31:0]              out_r_data,
    input  logic                     out_r_free,
    output logic                     out_full,
    output logic [31:0]              frames_ok,
    output logic [31:0]              frames_refused,
    output logic [31:0]              frames_unhandled,
    output logic [15:0]              last_result,
    // DMA command and the memory of the host.
    input  logic                     dma_flush,
    input  logic                     dma_cmd_valid,
    output logic                     dma_cmd_ready,
    input  logic [63:0]              dma_cmd_addr,
    input  logic [15:0]              dma_cmd_bytes,
    output logic                     req_valid,
    input  logic                     req_ready,
    output logic [63:0]              req_addr,
    output logic [15:0]              req_bytes,
    output logic [7:0]               req_tag,
    input  logic                     rsp_valid,
    input  logic [7:0]               rsp_tag,
    input  logic [31:0]              rsp_data,
    input  logic                     rsp_last,
    input  logic                     rsp_error,
    output logic                     dma_fault,
    output logic [2:0]               dma_cause,
    output logic [31:0]              sample_gaps,
    // Permission and orders.
    input  logic                     engine_enable,    // orders taken from frames; off by default
    output logic [31:0]              replies_dropped,
    input  logic                     emission_permit,
    input  logic                     arm_order,
    input  logic                     tx_cmd,
    input  logic                     interlock_closed,
    input  logic                     clock_locked,
    input  logic                     link_up,
    input  logic                     dac_ready,
    input  logic                     temp_ok,
    input  logic                     external_inhibit,
    input  logic                     mute_fb,
    input  logic                     permit_fb,
    input  logic                     fb_valid,
    input  logic                     mute_ack,
    input  logic                     loop_ok,
    input  logic                     cut_latched,
    input  logic                     ceiling_req,
    input  logic [31:0]              ceiling_value,
    input  logic                     load_req,
    input  logic [31:0]              load_sum_gain,
    input  logic [CHANNELS*32-1:0]   load_gain,
    input  logic [CHANNELS-1:0]      load_active,
    output logic [1:0]               load_result,
    // Signal and state.
    output logic                     out_valid,
    output logic signed [15:0]       out_i,
    output logic signed [15:0]       out_q,
    output logic                     tx_enable,
    output logic                     armed_state,
    output logic [31:0]              inhibit_reason,
    input  logic                     clear_req,        // in `safe_clk`
    input  logic [12:0]              clear_bits,
    input  logic [31:0]              clear_event,
    output logic                     clear_done,
    output logic [1:0]               clear_result,
    output logic [12:0]              fault_latched,
    output logic [31:0]              fault_events,
    output logic                     clock_beat
);
    // ------------------------------------------------------------------------------------------------ frames in
    logic [MAIL_ADDR_W-1:0] rx_addr;
    logic [31:0]            rx_data;
    logic                   rx_free, rx_disarm, rx_session;

    synwave_mailbox #(
        .WORDS(MAIL_WORDS), .ADDR_W(MAIL_ADDR_W), .MIN_BYTES(4), .A_LENGTH(MAIL_LENGTH), .A_DOORBELL(MAIL_DOORBELL),
        .A_COUNT(MAIL_DOORBELL + 1), .A_REFUSED(MAIL_DOORBELL + 2)
    ) inbound (
        .clk(bus_clk), .rst_n(rst_n), .w_en(in_w_en), .w_addr(in_w_addr), .w_data(in_w_data), .w_strb(4'hF),
        .r_addr(rx_addr), .r_data(rx_data), .r_free(rx_free), .full(in_full)
    );

    logic         msg_valid, engine_acting;
    logic [15:0]  msg_refusal, msg_type;
    logic [31:0]  msg_sequence, msg_transaction, msg_generation;
    logic [63:0]  msg_boot;
    logic [127:0] msg_words;

    synwave_host_rx #(.ADDR_W(MAIL_ADDR_W), .A_LENGTH(MAIL_LENGTH)) receiver (
        .clk(bus_clk), .rst_n(rst_n), .full(in_full), .r_addr(rx_addr), .r_data(rx_data), .r_free(rx_free),
        .msg_valid(msg_valid), .msg_refusal(msg_refusal), .msg_type(msg_type), .msg_sequence(msg_sequence),
        .msg_transaction(msg_transaction), .msg_boot(msg_boot), .msg_generation(msg_generation), .msg_words(msg_words),
        .engine_acting(engine_acting),
        .disarm(rx_disarm), .session_start(rx_session), .frames_ok(frames_ok), .frames_refused(frames_refused),
        .frames_unhandled(frames_unhandled), .last_result(last_result)
    );

    // Toggles carry the two orders to their clocks. Only a configuration clears them: a bus reset makes no event.
    logic session_toggle, disarm_toggle, session_seen;
    always_ff @(posedge bus_clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            session_toggle <= 1'b0;
            disarm_toggle <= 1'b0;
            session_seen <= 1'b0;
        end else begin
            if (rx_session) session_toggle <= ~session_toggle;
            if (rx_disarm) disarm_toggle <= ~disarm_toggle;
            if (!rst_n) session_seen <= 1'b0;
            else if (rx_session) session_seen <= 1'b1;
        end
    end

    // The orders come from the engine or from the plain ports, never from both.
    logic eng_arm, eng_tx;
    wire  arm_asked = engine_enable ? eng_arm : arm_order;
    wire  tx_asked = engine_enable ? eng_tx : tx_cmd;

    logic [2:0] session_sync, disarm_sync;
    logic [1:0] order_sync;
    logic       disarm_hold;
    wire        session_pulse = session_sync[2] ^ session_sync[1];

    always_ff @(posedge safe_clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) session_sync <= 3'b000;
        else session_sync <= {session_sync[1:0], session_toggle};
    end

    // A DISARM drops the arm order until the order itself has been seen down: arming again takes a fresh rise.
    always_ff @(posedge clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            disarm_sync <= 3'b000;
            order_sync <= 2'b00;
            disarm_hold <= 1'b0;
        end else begin
            disarm_sync <= {disarm_sync[1:0], disarm_toggle};
            order_sync <= {order_sync[0], arm_asked};
            if (disarm_sync[2] ^ disarm_sync[1]) disarm_hold <= 1'b1;
            else if (!order_sync[1]) disarm_hold <= 1'b0;
        end
    end
    wire armed = arm_asked & ~disarm_hold;

    // ------------------------------------------------------------------------------------------------ registers
    logic [31:0] heartbeat_bus, heartbeat_safe;
    logic        heartbeat_valid;
    logic [12:0] latched_bus;

    synwave_swctrl_regs control (
        .s_axi_aclk(bus_clk), .s_axi_aresetn(rst_n), .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready), .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready), .s_axi_bresp(s_axi_bresp),
        .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready), .s_axi_araddr(s_axi_araddr),
        .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready), .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(s_axi_rresp), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready), .fpga_ready(1'b1),
        .host_seen(session_seen), .clock_lock(clock_locked), .dac_ready(dac_ready), .fault_active(|latched_bus),
        .heartbeat_value(heartbeat_bus)
    );

    synwave_fault_view #(.WIDTH(32)) heartbeat_cross (
        .safe_clk(bus_clk), .cfg_rst_n(cfg_rst_n), .safe_word(heartbeat_bus), .bus_clk(safe_clk),
        .bus_rst_n(cfg_rst_n), .bus_word(heartbeat_safe), .valid(heartbeat_valid)
    );

    logic        ref_valid;
    logic [31:0] ceiling;          // the stored ceiling, from the gate
    synwave_status_regs #(.MEAS_CLK_HZ(MEAS_CLK_HZ), .GATE_PERIODS(GATE_PERIODS), .SETTLE_CYCLES(SETTLE_CYCLES)) status (
        .clk(bus_clk), .rst_n(rst_n), .meas_clk(meas_clk), .meas_rst_n(cfg_rst_n), .ref10m_in(ref10m_in),
        .pps_in(pps_in), .mute_requested(~tx_enable), .mute_fb(mute_fb), .detector_ready(fb_valid), .loop_ok(loop_ok),
        .cut_latched(cut_latched), .rf_permit_fb(permit_fb), .inhibit_reason(inhibit_reason), .level_ceiling(ceiling), .addr(st_addr),
        .rdata(st_rdata), .hit(), .ref_valid(ref_valid)
    );
    assign ref_alarm = ~ref_valid;

    // ------------------------------------------------------------------------------------------------ holdover
    logic holdover_blocked, holdover_cut;
    synwave_holdover_guard #(
        .FM_LIMIT_S(FM_LIMIT_S), .DAB_LIMIT_S(DAB_LIMIT_S), .GRACE_S(GRACE_S), .RECOVER_S(RECOVER_S)
    ) holdover (
        .clk(bus_clk), .rst_n(cfg_rst_n), .tick_1s(tick_1s), .reference_valid(ref_valid), .profile_dab(profile_dab),
        .profile_sfn(profile_sfn), .load(holdover_load), .load_spent_s(holdover_load_s), .renew(holdover_renew),
        .strict(holdover_strict), .guard_off(holdover_off), .never_referenced(never_referenced),
        .arm_blocked(holdover_blocked), .cut(holdover_cut), .spent_s(holdover_spent_s)
    );

    // What blocks arming does not drop what is already armed: that is `cut`, after the grace time.
    logic [1:0] blocked_sync, cut_sync;
    logic       holding;
    always_ff @(posedge clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            blocked_sync <= 2'b11;
            cut_sync <= 2'b11;
            holding <= 1'b0;
        end else begin
            blocked_sync <= {blocked_sync[0], holdover_blocked};
            cut_sync <= {cut_sync[0], holdover_cut};
            holding <= armed_state;
        end
    end
    wire ref_missing = cut_sync[1] | (blocked_sync[1] & ~holding);

    // ------------------------------------------------------------------------------------------------ DMA
    logic        reader_ready, block_done, block_room, sample_valid;
    logic [13:0] sample_index;
    logic [31:0] sample_word;
    logic [15:0] play_i, play_q;
    logic        feeding;

    assign dma_cmd_ready = reader_ready && block_room && !block_done;

    synwave_dma_reader #(.TIMEOUT_CYCLES(DMA_TIMEOUT), .MAX_BYTES(BLOCK_WORDS * 4)) reader (
        .clk(bus_clk), .rst_n(rst_n), .flush(dma_flush), .cmd_valid(dma_cmd_valid && block_room && !block_done),
        .cmd_ready(reader_ready), .cmd_addr(dma_cmd_addr), .cmd_bytes(dma_cmd_bytes), .req_valid(req_valid),
        .req_ready(req_ready), .req_addr(req_addr), .req_bytes(req_bytes), .req_tag(req_tag), .rsp_valid(rsp_valid),
        .rsp_tag(rsp_tag), .rsp_data(rsp_data), .rsp_last(rsp_last), .rsp_error(rsp_error), .wr_valid(sample_valid),
        .wr_index(sample_index), .wr_data(sample_word), .done(block_done), .fault(dma_fault), .cause(dma_cause),
        .error_count()
    );

    synwave_dma_playout #(.WORDS(BLOCK_WORDS)) playout (
        .bus_clk(bus_clk), .clk(clk), .rst_n(rst_n & cfg_rst_n), .wr_valid(sample_valid), .wr_index(sample_index),
        .wr_data(sample_word), .done(block_done), .room(block_room), .out_i(play_i), .out_q(play_q),
        .feeding(feeding), .gaps(sample_gaps)
    );

    // ------------------------------------------------------------------------------------------------ gate
    logic        mute_blind, over_ceiling, ceiling_done, load_done;
    logic [1:0]  ceiling_result;
    // What the order bridge puts into the gate.
    logic                    g_ceiling_req, g_load_req, br_mute_ack, br_clear_req;
    logic [31:0]             g_ceiling_value, g_load_sum, br_clear_event;
    logic [CHANNELS*32-1:0]  g_load_gain;
    logic [CHANNELS-1:0]     g_load_active;
    logic [15:0]             g_load_ramp, order_ramp;
    logic [12:0]             br_clear_bits;
    logic [4:0] first_cause;
    synwave_rf_gate #(
        .CHANNELS(CHANNELS), .RAMP_UP(RAMP_UP), .RAMP_DOWN(RAMP_DOWN), .HEARTBEAT_LIMIT(HEARTBEAT_LIMIT),
        .CLOCK_WINDOW(CLOCK_WINDOW), .CLOCK_MIN_EDGES(CLOCK_MIN_EDGES), .CLOCK_MAX_EDGES(CLOCK_MAX_EDGES),
        .MUTE_DEADLINE(MUTE_DEADLINE), .BLIND_LIMIT(BLIND_LIMIT), .CLK_PER_MS(CLK_PER_MS)
    ) gate (
        .clk(clk), .safe_clk(safe_clk), .cfg_rst_n(cfg_rst_n), .rst_n(rst_n), .emission_permit(emission_permit),
        .armed(armed), .tx_cmd(tx_asked), .interlock_closed(interlock_closed), .clock_locked(clock_locked),
        .link_up(link_up), .dac_ready(dac_ready), .temp_ok(temp_ok), .external_inhibit(external_inhibit),
        .ref_missing(ref_missing), .feeding(feeding), .session_start(session_pulse), .heartbeat(heartbeat_safe),
        .mute_fb(mute_fb), .permit_fb(permit_fb), .fb_valid(fb_valid), .mute_ack(mute_ack | br_mute_ack),
        .ceiling_req(g_ceiling_req), .ceiling_value(g_ceiling_value), .ceiling_done(ceiling_done),
        .ceiling_result(ceiling_result), .ceiling(ceiling), .load_req(g_load_req), .load_sum_gain(g_load_sum),
        .load_gain(g_load_gain), .load_active(g_load_active), .load_ramp_ms(g_load_ramp), .load_done(load_done),
        .load_result(load_result), .over_ceiling(over_ceiling), .level_moving(), .in_valid(1'b1),
        .in_i({{((CHANNELS-1)*16){1'b0}}, play_i}), .in_q({{((CHANNELS-1)*16){1'b0}}, play_q}), .out_valid(out_valid), .out_i(out_i),
        .out_q(out_q), .clear_req(engine_enable ? br_clear_req : clear_req),
        .clear_bits(engine_enable ? br_clear_bits : clear_bits),
        .clear_event(engine_enable ? br_clear_event : clear_event),
        .clear_done(clear_done), .clear_result(clear_result), .fault_latched(fault_latched),
        .fault_events(fault_events), .first_cause(first_cause), .tx_enable(tx_enable), .armed_state(armed_state),
        .mute_blind(mute_blind), .inhibit_reason(inhibit_reason), .clock_beat(clock_beat)
    );

    // ------------------------------------------------------------------------------------------------ FAULT_EVENT
    logic [63:0] uptime_us, event_us;
    logic [31:0] us_cycles, events_before;
    always_ff @(posedge safe_clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            uptime_us <= 64'd0;
            us_cycles <= 32'd0;
            events_before <= 32'd0;
            event_us <= 64'd0;
        end else begin
            if (us_cycles + 32'd1 >= SAFE_PER_US) begin
                us_cycles <= 32'd0;
                uptime_us <= uptime_us + 64'd1;
            end else begin
                us_cycles <= us_cycles + 32'd1;
            end
            events_before <= fault_events;
            if (events_before != fault_events) event_us <= uptime_us;
        end
    end

    // The word crosses whole: faults, kind of the mute fault, number of the last event and its time. It is held one
    // cycle behind the count, so that the time belongs to the number.
    logic [109:0] fault_word, fault_bus;
    logic         fault_valid;
    always_ff @(posedge safe_clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) fault_word <= '0;
        else if (events_before == fault_events) fault_word <= {event_us, fault_events, mute_blind, fault_latched};
    end

    synwave_fault_view #(.WIDTH(110)) fault_cross (
        .safe_clk(safe_clk), .cfg_rst_n(cfg_rst_n), .safe_word(fault_word), .bus_clk(bus_clk), .bus_rst_n(rst_n),
        .bus_word(fault_bus), .valid(fault_valid)
    );
    assign latched_bus = fault_bus[12:0];

    logic                   ev_w_en, ev_wants, ev_taken, rp_w_en, rp_owning, rp_taken;
    logic [MAIL_ADDR_W-1:0] ev_w_addr, rp_w_addr;
    logic [31:0]            ev_w_data, rp_w_data;

    // One number for every frame to the host, replies and events alike.
    logic [31:0] frames_sent;
    wire  [31:0] sequence_next = frames_sent + 32'd1;
    always_ff @(posedge bus_clk) begin
        if (!rst_n) frames_sent <= 32'd0;
        else if (ev_taken || rp_taken) frames_sent <= sequence_next;
    end

    synwave_fault_events #(.ADDR_W(MAIL_ADDR_W), .A_LENGTH(MAIL_LENGTH), .A_DOORBELL(MAIL_DOORBELL)) events (
        .clk(bus_clk), .rst_n(rst_n), .latched(latched_bus), .mute_blind(fault_bus[13]),
        .event_count(fault_bus[45:14]), .event_us(fault_bus[109:46]), .boot_id(boot_id), .generation(generation),
        .hold(rp_owning), .wants(ev_wants), .sequence_next(sequence_next), .sequence_taken(ev_taken),
        .full(out_full), .w_en(ev_w_en), .w_addr(ev_w_addr), .w_data(ev_w_data)
    );

    synwave_mailbox #(
        .WORDS(MAIL_WORDS), .ADDR_W(MAIL_ADDR_W), .MIN_BYTES(4), .A_LENGTH(MAIL_LENGTH), .A_DOORBELL(MAIL_DOORBELL),
        .A_COUNT(MAIL_DOORBELL + 1), .A_REFUSED(MAIL_DOORBELL + 2)
    ) outbound (
        .clk(bus_clk), .rst_n(rst_n), .w_en(ev_w_en | rp_w_en), .w_addr(rp_owning ? rp_w_addr : ev_w_addr),
        .w_data(rp_owning ? rp_w_data : ev_w_data), .w_strb(4'hF),
        .r_addr(out_r_addr), .r_data(out_r_data), .r_free(out_r_free), .full(out_full)
    );

    // ------------------------------------------------------------------------------------------------ message engine
    // State of the gate in the bus clock: independent bits, two flip-flops each.
    logic [35:0] state_meta, state_sync;
    logic [31:0] uptime_s;
    always_ff @(posedge bus_clk) begin
        if (!rst_n) begin
            state_meta <= 36'd0;
            state_sync <= 36'd0;
        end else begin
            state_meta <= {mute_fb & fb_valid, over_ceiling, tx_enable, armed_state, inhibit_reason};
            state_sync <= state_meta;
        end
    end
    always_ff @(posedge bus_clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) uptime_s <= 32'd0;
        else if (tick_1s) uptime_s <= uptime_s + 32'd1;
    end

    logic                   ceiling_go, ceiling_answer, level_go, level_answer, clear_go, clear_answer, clear_muted;
    logic [31:0]            order_ceiling, ceiling_stored, order_level, order_bits, order_event, committed_sum;
    logic [1:0]             order_ceiling_result, order_level_result, order_clear_result;
    logic [7:0]             order_channel;
    logic [CHANNELS*32-1:0] committed_gain;
    logic [CHANNELS-1:0]    committed_active;
    logic [12:0]            clear_left;

    synwave_msg_engine #(
        .ADDR_W(MAIL_ADDR_W), .A_LENGTH(MAIL_LENGTH), .A_DOORBELL(MAIL_DOORBELL), .CHANNELS(CHANNELS),
        .BUS_PER_MS(BUS_PER_MS), .ORDER_WAIT(ORDER_WAIT), .WATCHDOG_MS(WATCHDOG_MS)
    ) engine (
        .clk(bus_clk), .rst_n(rst_n), .engine_enable(engine_enable), .msg_valid(msg_valid),
        .msg_refusal(msg_refusal), .msg_type(msg_type), .msg_sequence(msg_sequence),
        .msg_transaction(msg_transaction), .msg_boot(msg_boot), .msg_generation(msg_generation),
        .msg_words(msg_words), .acting(engine_acting), .boot_id(boot_id), .generation(generation),
        .armed_state(state_sync[32]), .tx_enable(state_sync[33]), .inhibit_reason(state_sync[31:0]),
        .over_ceiling(state_sync[34]), .muted(state_sync[35]), .fault_latched(latched_bus), .uptime_s(uptime_s),
        .arm_order(eng_arm), .tx_order(eng_tx), .ceiling_go(ceiling_go), .ceiling_value(order_ceiling),
        .ceiling_answer(ceiling_answer), .ceiling_result(order_ceiling_result), .ceiling_stored(ceiling_stored),
        .level_go(level_go), .level_channel(order_channel), .level_gain(order_level), .level_ramp_ms(order_ramp),
        .level_answer(level_answer), .level_result(order_level_result),
        .committed_sum(committed_sum), .committed_gain(committed_gain),
        .committed_active(committed_active), .clear_go(clear_go), .clear_bits(order_bits),
        .clear_event(order_event), .clear_answer(clear_answer), .clear_result(order_clear_result),
        .clear_muted(clear_muted), .clear_left(clear_left), .full(out_full), .others_want(ev_wants),
        .owning(rp_owning), .w_en(rp_w_en), .w_addr(rp_w_addr), .w_data(rp_w_data), .sequence_next(sequence_next),
        .sequence_taken(rp_taken), .replies_dropped(replies_dropped)
    );

    synwave_order_bridge #(.CHANNELS(CHANNELS)) bridge (
        .bus_clk(bus_clk), .clk(clk), .safe_clk(safe_clk), .cfg_rst_n(cfg_rst_n), .ceiling_go(ceiling_go),
        .ceiling_value(order_ceiling), .ceiling_answer(ceiling_answer), .ceiling_result(order_ceiling_result),
        .ceiling_stored(ceiling_stored), .level_go(level_go), .level_channel(order_channel), .level_gain(order_level),
        .level_ramp_ms(order_ramp), .level_answer(level_answer), .level_result(order_level_result),
        .committed_sum(committed_sum),
        .committed_gain(committed_gain), .committed_active(committed_active), .clear_go(clear_go),
        .clear_bits(order_bits), .clear_event(order_event), .clear_answer(clear_answer),
        .clear_result(order_clear_result), .clear_muted(clear_muted), .clear_left(clear_left),
        .port_ceiling_req(ceiling_req), .port_ceiling_value(ceiling_value), .port_load_req(load_req),
        .port_load_sum(load_sum_gain), .port_load_gain(load_gain), .port_load_active(load_active),
        .gate_ceiling_req(g_ceiling_req), .gate_ceiling_value(g_ceiling_value), .gate_ceiling_done(ceiling_done),
        .gate_ceiling_result(ceiling_result), .gate_ceiling(ceiling), .gate_load_req(g_load_req),
        .gate_load_sum(g_load_sum), .gate_load_gain(g_load_gain), .gate_load_active(g_load_active),
        .gate_load_ramp_ms(g_load_ramp), .gate_load_done(load_done), .gate_load_result(load_result),
        .mute_fb(mute_fb), .fb_valid(fb_valid),
        .gate_mute_ack(br_mute_ack), .gate_clear_req(br_clear_req), .gate_clear_bits(br_clear_bits),
        .gate_clear_event(br_clear_event), .gate_clear_done(clear_done), .gate_clear_result(clear_result),
        .gate_fault_latched(fault_latched)
    );
endmodule
