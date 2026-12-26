// =============================================================================
// SYNWAVE - tb/synwave_top_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// The joined design: samples by DMA to the output, frames in (session, disarm, refused ones), FAULT_EVENT frames out read
// back through the frame checker, the holdover back-up and the failures of heartbeat, detector, DMA and bus. A host and
// a memory are modelled here. Every figure is invented and every input simulated.
module synwave_top_tb;
    import synwave_frame_pkg::*;

    localparam logic [31:0] HALF = 32'h8000_0000;
    localparam int BLOCK = 256, SAMPLE = 12000;
    localparam logic [10:0] LENGTH_AT = 11'h500, DOORBELL_AT = 11'h501;

    logic bus_clk = 1'b0, clk = 1'b0, safe_clk = 1'b0, meas_clk = 1'b0, ref10m_in = 1'b0, ref_on = 1'b0;
    always #4 bus_clk = ~bus_clk;
    always #5 clk = ~clk;
    initial #1.3 forever #2.5 safe_clk = ~safe_clk;
    always #4.883 meas_clk = ~meas_clk;
    always #50 ref10m_in = ref_on & ~ref10m_in;

    logic cfg_rst_n = 1'b0, rst_n = 1'b0;
    logic [63:0] boot_id = 64'h1122_3344_5566_7788;
    logic [31:0] generation = 32'd3;
    logic [11:0] s_axi_awaddr = 12'd0, s_axi_araddr = 12'd0, st_addr = 12'h058;
    logic s_axi_awvalid = 1'b0, s_axi_wvalid = 1'b0, s_axi_arvalid = 1'b0, s_axi_bready = 1'b1, s_axi_rready = 1'b1;
    logic [31:0] s_axi_wdata = 32'd0, st_rdata, s_axi_rdata;
    logic [3:0] s_axi_wstrb = 4'hF;
    logic s_axi_awready, s_axi_wready, s_axi_bvalid, s_axi_arready, s_axi_rvalid;
    logic [1:0] s_axi_bresp, s_axi_rresp;
    logic pps_in = 1'b0, tick_1s = 1'b0, profile_dab = 1'b0, profile_sfn = 1'b0;
    logic holdover_strict = 1'b0, holdover_off = 1'b0, holdover_load = 1'b0, holdover_renew = 1'b0;
    logic [31:0] holdover_load_s = 32'd0, holdover_spent_s;
    logic never_referenced, ref_alarm;
    logic in_w_en = 1'b0, out_r_free = 1'b0, in_full, out_full;
    logic [10:0] in_w_addr = 11'd0, out_r_addr = 11'd0;
    logic [31:0] in_w_data = 32'd0, out_r_data, frames_ok, frames_refused, frames_unhandled;
    logic [15:0] last_result;
    logic dma_flush = 1'b0, dma_cmd_valid, dma_cmd_ready, req_valid, req_ready = 1'b1, rsp_valid = 1'b0;
    logic [63:0] dma_cmd_addr = 64'h1000, req_addr;
    logic [15:0] dma_cmd_bytes = 16'(BLOCK * 4), req_bytes;
    logic [7:0] req_tag, rsp_tag = 8'd0;
    logic [31:0] rsp_data = 32'd0, sample_gaps;
    logic rsp_last = 1'b0, rsp_error = 1'b0, dma_fault;
    logic [2:0] dma_cause;
    logic emission_permit = 1'b0, arm_order = 1'b0, tx_cmd = 1'b0;
    logic engine_enable = 1'b0;      // factory state: the orders are the plain ports
    logic [31:0] replies_dropped, host_sequence = 32'd0;
    logic interlock_closed = 1'b1, clock_locked = 1'b1, link_up = 1'b1, dac_ready = 1'b1, temp_ok = 1'b1;
    logic external_inhibit = 1'b0, fb_valid = 1'b1, mute_ack = 1'b0, loop_ok = 1'b1, cut_latched = 1'b0;
    logic ceiling_req = 1'b0, load_req = 1'b0;
    logic [31:0] ceiling_value = 32'd0, load_sum_gain = 32'd0;
    logic [127:0] load_gain = '0;
    logic [3:0] load_active = 4'd0;
    logic [1:0] load_result, clear_result;
    logic out_valid, tx_enable, armed_state, clear_done, clock_beat;
    logic signed [15:0] out_i, out_q;
    logic [31:0] inhibit_reason, clear_event = 32'd0, fault_events;
    logic clear_req = 1'b0;
    logic [12:0] clear_bits = 13'd0, fault_latched;

    logic stuck_silent = 1'b0;
    wire permit_fb = tx_enable;
    wire mute_fb = stuck_silent ? 1'b1 : ~tx_enable;

    synwave_top #(
        .RAMP_UP(16384), .RAMP_DOWN(32768), .HEARTBEAT_LIMIT(2000), .CLOCK_WINDOW(80), .CLOCK_MIN_EDGES(8),
        .CLOCK_MAX_EDGES(12), .MUTE_DEADLINE(100), .BLIND_LIMIT(200), .DMA_TIMEOUT(600), .BLOCK_WORDS(BLOCK),
        .FM_LIMIT_S(5), .DAB_LIMIT_S(3), .GRACE_S(1), .RECOVER_S(3), .GATE_PERIODS(2000), .SETTLE_CYCLES(20),
        .BUS_PER_MS(100), .WATCHDOG_MS(50),
        .CLK_PER_MS(400)
    ) dut (.*);

    // ------------------------------------------------------------------------------------------------ the host memory
    logic answering = 1'b1;
    integer words_left = 0;
    always @(posedge bus_clk) begin
        if (req_valid && req_ready && answering) begin
            words_left <= req_bytes / 4;
            rsp_tag <= req_tag;
        end else if (rsp_valid) begin
            words_left <= words_left - 1;
        end
    end
    always @(negedge bus_clk) begin
        rsp_valid = words_left > 0;
        rsp_last = words_left == 1;
        rsp_data = {16'(-SAMPLE), 16'(SAMPLE)};
    end

    logic streaming = 1'b0;
    assign dma_cmd_valid = streaming;

    // ------------------------------------------------------------------------------------------------ the host
    logic beating = 1'b1;
    logic [31:0] beat = 32'd0;
    always begin
        #2000;
        if (beating && rst_n) begin
            beat = beat + 32'd1;
            @(negedge bus_clk);
            s_axi_awaddr = 12'hB40;
            s_axi_wdata = beat;
            s_axi_awvalid = 1'b1;
            s_axi_wvalid = 1'b1;
            @(negedge bus_clk);
            s_axi_awvalid = 1'b0;
            s_axi_wvalid = 1'b0;
        end
    end

    integer failures = 0;
    logic [31:0] answer [0:24];        // the last reply read, word by word
    logic [31:0] frame [0:19];
    logic [31:0] got [0:16];

    always @(posedge clk) begin
        if (cfg_rst_n && tx_enable !== 1'b1 && (out_i !== 16'sd0 || out_q !== 16'sd0)) begin
            failures = failures + 1;
            $display("FAIL samples without permission at %0t", $time);
        end
    end

    function automatic logic [31:0] crc_word(input logic [31:0] crc, input logic [31:0] data);
        logic [31:0] next;
        next = crc;
        for (int b = 0; b < 4; b = b + 1) begin
            next = next ^ {24'd0, data[b*8 +: 8]};
            for (int i = 0; i < 8; i = i + 1)
                next = (next >> 1) ^ (CRC32C_POLYNOMIAL & {32{next[0]}});
        end
        return next;
    endfunction

    task automatic peek(input logic [10:0] address, output logic [31:0] value);
        @(negedge bus_clk) out_r_addr = address;
        @(negedge bus_clk) value = out_r_data;
    endtask

    task automatic check(input logic ok, input string what);
        if (ok !== 1'b1) begin
            failures = failures + 1;
            $display("FAIL %s at %0t (inhibit %h, latched %h)", what, $time, inhibit_reason, fault_latched);
        end
    endtask

    task automatic cycles(input integer n);
        repeat (n) @(negedge clk);
    endtask

    task automatic mail(input logic [10:0] address, input logic [31:0] data);
        @(negedge bus_clk);
        in_w_en = 1'b1;
        in_w_addr = address;
        in_w_data = data;
        @(negedge bus_clk);
        in_w_en = 1'b0;
    endtask

    // A frame of the host with up to six words of payload; `spoil` breaks its last CRC.
    task automatic send(input logic [15:0] kind, input logic [15:0] flags, input integer payload,
                        input logic [31:0] p0, input logic [31:0] p2, input logic spoil);
        logic [31:0] crc;
        integer words;
        frame[0] = MAGIC;
        frame[1] = 32'h0000_0001;
        frame[2] = {flags, kind};
        frame[3] = payload * 4;
        host_sequence = host_sequence + 32'd1;
        frame[4] = host_sequence;
        frame[5] = 32'd0;
        frame[6] = boot_id[31:0];
        frame[7] = boot_id[63:32];
        frame[8] = generation;
        crc = 32'hFFFF_FFFF;
        for (int i = 0; i < 9; i = i + 1) crc = crc_word(crc, frame[i]);
        frame[9] = ~crc_word(crc, 32'd0);
        for (int i = 0; i < payload; i = i + 1) frame[10 + i] = i == 0 ? p0 : i == 2 ? p2 : 32'd0;
        words = 10 + payload;
        crc = 32'hFFFF_FFFF;
        for (int i = 0; i < words; i = i + 1) crc = crc_word(crc, frame[i]);
        frame[words] = ~crc ^ {31'd0, spoil};
        for (int i = 0; i <= words; i = i + 1) mail(11'(i), frame[i]);
        mail(LENGTH_AT, (words + 1) * 4);
        mail(DOORBELL_AT, 32'd1);
        while (in_full) @(negedge bus_clk);
        cycles(20);
    endtask

    // Reads the reply the engine left and frees the outbound mailbox: {result, message type}.
    task automatic reply(input logic [15:0] kind, input logic [15:0] result);
        logic [31:0] value, first;
        integer waited;
        waited = 0;
        while (out_full !== 1'b1 && waited < 2000) begin
            @(negedge bus_clk);
            waited = waited + 1;
        end
        check(out_full, "no reply");
        peek(11'd2, value);
        peek(11'd10, first);
        check(value == {FLAG_RESPONSE, kind} && first[15:0] == result, "the reply");
        if (first[15:0] !== result || value[15:0] !== kind) $display("reply %h result %0d", value, first[15:0]);
        @(negedge bus_clk) out_r_free = 1'b1;
        @(negedge bus_clk) out_r_free = 1'b0;
        cycles(10);
    endtask

    // An order with its transaction and up to four words of payload, then its reply: type and result.
    task automatic order(input logic [15:0] kind, input integer txn, input integer payload, input logic [31:0] w0,
                         input logic [31:0] w1, input logic [31:0] w2, input logic [31:0] w3,
                         input logic [15:0] replied, input logic [15:0] result);
        logic [31:0] crc, value;
        integer words;
        host_sequence = host_sequence + 32'd1;
        frame[0] = MAGIC;
        frame[1] = 32'h0000_0001;
        frame[2] = {16'd0, kind};
        frame[3] = payload * 4;
        frame[4] = host_sequence;
        frame[5] = txn;
        frame[6] = boot_id[31:0];
        frame[7] = boot_id[63:32];
        frame[8] = generation;
        crc = 32'hFFFF_FFFF;
        for (int i = 0; i < 9; i = i + 1) crc = crc_word(crc, frame[i]);
        frame[9] = ~crc_word(crc, 32'd0);
        if (payload > 0) frame[10] = w0;
        if (payload > 1) frame[11] = w1;
        if (payload > 2) frame[12] = w2;
        if (payload > 3) frame[13] = w3;
        words = 10 + payload;
        crc = 32'hFFFF_FFFF;
        for (int i = 0; i < words; i = i + 1) crc = crc_word(crc, frame[i]);
        frame[words] = ~crc;
        for (int i = 0; i <= words; i = i + 1) mail(11'(i), frame[i]);
        mail(LENGTH_AT, (words + 1) * 4);
        mail(DOORBELL_AT, 32'd1);
        take_reply(replied, result);
    endtask

    // Reads the whole reply into `answer`, passes it through the frame checker and frees the mailbox.
    task automatic take_reply(input logic [15:0] kind, input logic [15:0] result);
        logic [31:0] value;
        integer waited, bytes;
        waited = 0;
        while (out_full !== 1'b1 && waited < 20000) begin
            @(negedge bus_clk);
            waited = waited + 1;
        end
        check(out_full, "no reply to the order");
        peek(LENGTH_AT, value);
        bytes = value;
        for (int i = 0; i < bytes / 4; i = i + 1) begin
            peek(11'(i), value);
            answer[i] = value;
        end
        for (int i = 0; i < bytes; i = i + 1) begin
            @(negedge bus_clk);
            check_valid = 1'b1;
            check_data = answer[i / 4][(i % 4) * 8 +: 8];
            check_last = i == bytes - 1;
        end
        @(negedge bus_clk);
        check_valid = 1'b0;
        check_last = 1'b0;
        check(check_done && check_result == RESULT_OK && check_type == kind && check_flags == FLAG_RESPONSE,
              "the frame checker refuses the reply");
        if (check_type !== kind || answer[10][15:0] !== result)
            $display("reply type %h result %0d, wanted %h %0d", check_type, answer[10][15:0], kind, result);
        check(answer[10][15:0] == result && answer[13] == generation, "reply prefix");
        @(negedge bus_clk) out_r_free = 1'b1;
        @(negedge bus_clk) out_r_free = 1'b0;
        cycles(20);
    endtask

    task automatic hello(input logic [31:0] session);
        send(MSG_HELLO, 16'd0, 6, 32'd0, session, 1'b0);
    endtask

    // ------------------------------------------------------------------------------------------------ frames out
    logic check_valid = 1'b0, check_last = 1'b0, check_done, answerable;
    logic [7:0] check_data = 8'd0;
    logic [15:0] check_result, check_type, check_flags;
    synwave_frame_check verifier (
        .clk(bus_clk), .rst_n(cfg_rst_n), .in_valid(check_valid), .in_data(check_data), .in_last(check_last),
        .done(check_done), .result(check_result), .answerable(answerable), .message_type(check_type),
        .flags(check_flags), .sequence_number(), .transaction_id(), .boot_id(), .generation()
    );

    task automatic take_event(input integer code, input integer raw);
        logic [31:0] value;
        integer waited;
        waited = 0;
        while (out_full !== 1'b1 && waited < 2000) begin
            @(negedge bus_clk);
            waited = waited + 1;
        end
        check(out_full, "no FAULT_EVENT");
        $display("event %0d: full=%b", code, out_full);
        peek(LENGTH_AT, value);
        check(value == 32'd68, "event length");
        $display("event %0d: length %0d", code, value);
        // Through a variable: the simulator does not take an array word as the output of a task.
        for (int i = 0; i < 17; i = i + 1) begin
            peek(11'(i), value);
            got[i] = value;
        end
        for (int i = 0; i < 68; i = i + 1) begin
            @(negedge bus_clk);
            check_valid = 1'b1;
            check_data = got[i / 4][(i % 4) * 8 +: 8];
            check_last = i == 67;
        end
        @(negedge bus_clk);
        check_valid = 1'b0;
        check_last = 1'b0;
        $display("event %0d: checked %b result %0d", code, check_done, check_result);
        check(check_done && check_result == RESULT_OK && check_type == MSG_FAULT_EVENT && check_flags == FLAG_EVENT,
              "the frame checker refuses the event");
        check(got[6] == boot_id[31:0] && got[7] == boot_id[63:32] && got[8] == generation, "event context");
        check(got[10] == code && got[11] == 32'h0003_0003 && got[13] == raw, "event payload");
        check(got[12] == fault_events, "event number");
        @(negedge bus_clk) out_r_free = 1'b1;
        @(negedge bus_clk) out_r_free = 1'b0;
        cycles(10);
    endtask

    // ------------------------------------------------------------------------------------------------ the operator
    task automatic go;
        tx_cmd = 1'b0;
        arm_order = 1'b0;
        cycles(10);
        arm_order = 1'b1;
        cycles(12);
        tx_cmd = 1'b1;
        cycles(700);
    endtask

    task automatic recover;
        arm_order = 1'b0;
        tx_cmd = 1'b0;
        cycles(100);
        mute_ack = 1'b1;
        cycles(10);
        mute_ack = 1'b0;
        cycles(10);
        if (fault_latched != 0) begin
            @(negedge safe_clk);
            clear_bits = fault_latched;
            clear_event = fault_events;
            clear_req = 1'b1;
            @(negedge safe_clk);
            clear_req = 1'b0;
            check(clear_done && clear_result == 2'd0, "fault cleared");
        end
        cycles(30);
    endtask

    task automatic seconds(input integer count);
        repeat (count) begin
            @(negedge bus_clk) tick_1s = 1'b1;
            @(negedge bus_clk) tick_1s = 1'b0;
        end
        cycles(20);
    endtask

    task automatic renew;
        @(negedge bus_clk) holdover_renew = 1'b1;
        @(negedge bus_clk) holdover_renew = 1'b0;
        cycles(20);
    endtask

    task automatic on_air(input string what);
        // Between two blocks a sample may be zero: watch a stretch.
        integer heard;
        heard = 0;
        repeat (600) begin
            @(negedge clk);
            if (out_i !== 16'sd0) heard = heard + 1;
        end
        check(tx_enable && heard > 300, what);
    endtask

    // The largest sample of a stretch: between two blocks a sample may be zero.
    task automatic loudest(input integer length, output integer top);
        top = 0;
        repeat (length) begin
            @(negedge clk);
            if ($signed(out_i) > top) top = $signed(out_i);
        end
    endtask

    task automatic dark(input string what);
        check(!tx_enable && out_i == 0 && out_q == 0, what);
    endtask

    initial begin
        #60_000_000 $fatal(1, "synwave_top_tb timed out");
    end

    logic [31:0] gaps_before;
    integer heard_level;

    initial begin
        cycles(10);
        cfg_rst_n = 1'b1;
        rst_n = 1'b1;
        cycles(200);
        recover;

        // ---------------------------------------------------------------- factory state and frames in
        $display("stage: factory state and frames in");
        dark("after configuration");
        check(inhibit_reason[11] && inhibit_reason[1], "no ceiling and no heartbeat");
        send(MSG_CONFIG_ABORT, 16'd0, 0, 32'd0, 32'd0, 1'b0);
        check(frames_ok == 1 && frames_unhandled == 1, "a message the logic does not handle");
        reply(MSG_NACK, RESULT_NOT_READY);
        send(MSG_HELLO, 16'd0, 6, 32'd0, 32'd5, 1'b1);
        check(frames_refused == 1 && last_result == RESULT_BAD_CRC, "a broken frame is counted");
        send(MSG_HELLO, 16'd1, 6, 32'd0, 32'd5, 1'b0);
        check(frames_refused == 2 && last_result == RESULT_BAD_SCHEMA, "a frame marked as a response is refused");
        reply(MSG_NACK, RESULT_BAD_SCHEMA);
        cycles(500);
        check(inhibit_reason[1], "no session, no heartbeat");
        hello(32'h5E55_0001);
        reply(MSG_HELLO_ACK, RESULT_OK);
        cycles(1000);
        check(!inhibit_reason[1], "HELLO opens the session and the heartbeat counts");

        @(negedge clk);
        ceiling_value = HALF;
        ceiling_req = 1'b1;
        @(negedge clk) ceiling_req = 1'b0;
        load_sum_gain = HALF;
        load_gain = {96'd0, HALF};
        load_active = 4'b0001;
        @(negedge clk) load_req = 1'b1;
        @(negedge clk) load_req = 1'b0;
        check(load_result == 2'd0, "level loaded");
        streaming = 1'b1;
        cycles(1000);
        dark("samples waiting are not samples sent");

        // ---------------------------------------------------------------- on air without ever having had a reference
        $display("stage: on air without ever having had a reference");
        emission_permit = 1'b1;
        go;
        on_air("a unit that never had a reference emits");
        check(never_referenced && ref_alarm && !inhibit_reason[8], "and says so");
        gaps_before = sample_gaps;
        cycles(2000);
        check(sample_gaps == gaps_before, "the stream of blocks has no gap");

        // ---------------------------------------------------------------- DISARM
        $display("stage: DISARM");
        send(MSG_ENGINE_DISARM, 16'd0, 1, 32'd0, 32'd0, 1'b0);
        reply(MSG_ENGINE_DISARM_ACK, RESULT_OK);
        dark("a DISARM frame cuts");
        check(!armed_state, "and disarms");
        cycles(500);
        dark("with the orders still up");
        go;
        on_air("a fresh arm after DISARM");

        // ---------------------------------------------------------------- heartbeat lost
        $display("stage: heartbeat lost");
        beating = 1'b0;
        cycles(1500);
        dark("heartbeat lost");
        check(fault_latched[1], "latched");
        $display("latched %h, outbound full %b", fault_latched, out_full);
        take_event(1, 0);
        cycles(300);
        check(!out_full, "one frame for one fault");
        beating = 1'b1;
        cycles(600);
        dark("nothing returns by itself");
        recover;
        go;
        on_air("after the fault is cleared");

        // ---------------------------------------------------------------- blind detector
        $display("stage: blind detector");
        stuck_silent = 1'b1;
        cycles(600);
        dark("a detector silent on air");
        take_event(6, 2);
        stuck_silent = 1'b0;
        recover;
        go;
        on_air("with the detector back");

        // ---------------------------------------------------------------- the memory stops answering
        $display("stage: the memory stops answering");
        answering = 1'b0;
        cycles(2000);
        check(dma_fault && dma_cause == 3'd3, "the DMA read times out");
        check(tx_enable && out_i == 0 && fault_latched == 0, "silence, and no blind latch without content");
        answering = 1'b1;
        streaming = 1'b0;
        @(negedge bus_clk) dma_flush = 1'b1;
        @(negedge bus_clk) dma_flush = 1'b0;
        streaming = 1'b1;
        cycles(1000);
        on_air("samples again after a flush");

        // ---------------------------------------------------------------- bus reset with a fault latched
        $display("stage: bus reset with a fault latched");
        interlock_closed = 1'b0;
        cycles(50);
        interlock_closed = 1'b1;
        take_event(3, 0);
        streaming = 1'b0;
        arm_order = 1'b0;               // a bus reset with the order up would also latch the lost heartbeat
        tx_cmd = 1'b0;
        cycles(10);
        rst_n = 1'b0;
        cycles(20);
        rst_n = 1'b1;
        take_event(3, 0);        // sent again
        recover;
        streaming = 1'b1;
        hello(32'h5E55_0001);
        reply(MSG_HELLO_ACK, RESULT_OK);
        cycles(1000);
        go;
        on_air("after the bus reset and a new session");

        // ---------------------------------------------------------------- the strict rule, off by default
        $display("stage: the strict rule, off by default");
        arm_order = 1'b0;
        tx_cmd = 1'b0;
        cycles(100);
        profile_dab = 1'b1;
        holdover_strict = 1'b1;
        cycles(20);
        go;
        dark("strict: DAB without reference is not armed");
        check(inhibit_reason[8], "reference missing");
        st_addr = 12'h058;
        cycles(10);
        check(st_rdata[8], "and INHIBIT_REASON reads it");
        holdover_strict = 1'b0;
        go;
        on_air("not strict: it emits");

        // ---------------------------------------------------------------- a reference, then lost
        $display("stage: a reference, then lost");
        ref_on = 1'b1;
        #600_000;
        check(!never_referenced && !ref_alarm, "the reference is measured");
        st_addr = 12'h068;
        cycles(10);
        check(st_rdata[1], "REF_STATUS valid");
        ref_on = 1'b0;
        #5000;
        check(ref_alarm, "reference lost");
        on_air("still on air on its own clock");
        seconds(2);
        renew;
        check(holdover_spent_s == 0, "renewed before the time is used up");
        seconds(3);
        check(holdover_spent_s == 3, "time used up");
        on_air("what is on air stays until the grace ends");
        seconds(1);
        cycles(100);
        dark("cut after the grace");
        go;
        dark("and no new arm");
        holdover_off = 1'b1;
        go;
        on_air("the back-up switched off by the software");
        holdover_off = 1'b0;
        cycles(100);
        dark("and on again");
        renew;
        go;
        on_air("renewed by a person");

        // ---------------------------------------------------------------- the orders come as frames
        $display("stage: the orders come as frames");
        arm_order = 1'b0;
        tx_cmd = 1'b0;
        cycles(100);
        engine_enable = 1'b1;
        go;
        dark("with the engine on the plain orders do nothing");
        arm_order = 1'b0;
        tx_cmd = 1'b0;
        hello(32'hC0DE_0001);
        take_reply(MSG_HELLO_ACK, RESULT_OK);
        check(answer[11] == host_sequence, "the reply cites the sequence of the request");
        check(answer[19] == 32'd4096 && answer[20] == 32'd50 && answer[21] == 32'd0, "HELLO_ACK");
        cycles(1000);
        order(MSG_GET_STATUS, 0, 0, 0, 0, 0, 0, MSG_STATUS_REPLY, RESULT_OK);
        check(answer[15] == 32'd3 && answer[16] == 32'd0 && answer[17] == 32'd0 && answer[19] == 32'd1,
              "status: disarmed and muted");

        // The ceiling, and what an arm needs.
        order(MSG_LEVEL_CEILING_SET_REQUEST, 1, 2, 32'h2000_0000, 0, 0, 0, MSG_LEVEL_CEILING_SET_REPLY, RESULT_OK);
        check(answer[15] == 32'h2000_0000, "ceiling stored");
        order(MSG_ENGINE_ARM_REQUEST, 2, 2, 32'd60000, 0, 0, 0, MSG_ENGINE_ARM_REPLY, RESULT_OUT_OF_RANGE);
        check(!armed_state, "a level above the ceiling is not armed");
        order(MSG_LEVEL_CEILING_SET_REQUEST, 3, 2, 32'd0, 0, 0, 0, MSG_LEVEL_CEILING_SET_REPLY, RESULT_OUT_OF_RANGE);
        order(MSG_LEVEL_CEILING_SET_REQUEST, 4, 2, HALF, 0, 0, 0, MSG_LEVEL_CEILING_SET_REPLY, RESULT_OK);
        st_addr = 12'h070;
        cycles(10);
        check(st_rdata == HALF, "LEVEL_CEILING reads it");
        interlock_closed = 1'b0;
        cycles(20);
        order(MSG_ENGINE_ARM_REQUEST, 5, 2, 32'd60000, 0, 0, 0, MSG_ENGINE_ARM_REPLY, RESULT_INTERLOCK_ACTIVE);
        check(answer[16][3], "the cause is told");
        interlock_closed = 1'b1;
        cycles(20);

        // Arm, repeat, conflict, activate.
        order(MSG_ENGINE_ARM_REQUEST, 6, 2, 32'd60000, 0, 0, 0, MSG_ENGINE_ARM_REPLY, RESULT_OK);
        check(armed_state && !tx_enable && answer[15] == 32'd6, "armed and muted");
        order(MSG_ENGINE_ARM_REQUEST, 6, 2, 32'd60000, 0, 0, 0, MSG_ENGINE_ARM_REPLY, RESULT_OK);
        check(armed_state && !tx_enable && answer[15] == 32'd6, "a repetition answers the same");
        order(MSG_ENGINE_ARM_REQUEST, 6, 2, 32'd100, 0, 0, 0, MSG_NACK, RESULT_TXN_CONFLICT);
        order(MSG_TX_ACTIVATE_REQUEST, 7, 1, 32'd99, 0, 0, 0, MSG_TX_ACTIVATE_REPLY, RESULT_BAD_STATE);
        dark("another arm identifier does not activate");
        order(MSG_TX_ACTIVATE_REQUEST, 8, 1, 32'd6, 0, 0, 0, MSG_TX_ACTIVATE_REPLY, RESULT_OK);
        cycles(700);
        on_air("on air by frames");
        order(MSG_GET_STATUS, 0, 0, 0, 0, 0, 0, MSG_STATUS_REPLY, RESULT_OK);
        check(answer[15] == 32'd10 && answer[16] == 32'd1 && answer[19] == 32'd0, "status: on air");

        // Level on air: within what was committed, never above.
        order(MSG_LEVEL_CEILING_SET_REQUEST, 9, 2, HALF, 0, 0, 0, MSG_LEVEL_CEILING_SET_REPLY, RESULT_BAD_STATE);
        order(MSG_LEVEL_SET_REQUEST, 10, 4, {16'd100, 16'd255}, 32'h4000_0000, generation, 0, MSG_LEVEL_SET_REPLY,
              RESULT_OK);
        check(answer[15] == 32'h4000_0000, "the level applied");
        // 100 ms of 400 cycles each: a quarter of the way it is still between the two levels.
        cycles(10000);
        loudest(600, heard_level);
        check(heard_level > SAMPLE / 8 + 100 && heard_level < SAMPLE / 4 - 50, "the level moves over ramp_ms");
        cycles(35000);
        loudest(600, heard_level);
        check(heard_level <= SAMPLE / 8 + 2 && heard_level >= SAMPLE / 8 - 2, "the level reached");
        on_air("still on air at the lower level");
        order(MSG_LEVEL_SET_REQUEST, 11, 4, {16'd100, 16'd255}, 32'hC000_0000, generation, 0, MSG_LEVEL_SET_REPLY,
              RESULT_OUT_OF_RANGE);
        order(MSG_LEVEL_SET_REQUEST, 12, 4, {16'd5, 16'd255}, 32'h4000_0000, generation, 0, MSG_LEVEL_SET_REPLY,
              RESULT_OUT_OF_RANGE);
        order(MSG_LEVEL_SET_REQUEST, 13, 4, {16'd100, 16'd2}, 32'h1000_0000, generation, 0, MSG_LEVEL_SET_REPLY,
              RESULT_OUT_OF_RANGE);
        order(MSG_LEVEL_SET_REQUEST, 14, 4, {16'd100, 16'd255}, 32'h4000_0000, 32'd9, 0, MSG_LEVEL_SET_REPLY,
              RESULT_STALE_CONTEXT);
        order(MSG_LEVEL_SET_REQUEST, 15, 4, {16'd100, 16'd0}, 32'h4000_0000, generation, 0, MSG_LEVEL_SET_REPLY,
              RESULT_OK);
        order(MSG_ENGINE_DISARM, 0, 1, 0, 0, 0, 0, MSG_ENGINE_DISARM_ACK, RESULT_OK);
        dark("DISARM");
        check(!armed_state, "disarmed by the frame");

        // DISARM does not move the sequence: the next arm needs the state read first.
        order(MSG_GET_STATUS, 0, 0, 0, 0, 0, 0, MSG_STATUS_REPLY, RESULT_OK);
        check(answer[15] == 32'd3, "status: disarmed again");

        // An arm that is not activated in time is given up.
        order(MSG_ENGINE_ARM_REQUEST, 16, 2, 32'd5, 0, 0, 0, MSG_ENGINE_ARM_REPLY, RESULT_OK);
        cycles(2000);
        check(!armed_state, "the arm ran out");
        order(MSG_TX_ACTIVATE_REQUEST, 17, 1, 32'd16, 0, 0, 0, MSG_TX_ACTIVATE_REPLY, RESULT_BAD_STATE);

        // A jump of the sequence: read the state before arming.
        host_sequence = host_sequence + 32'd5;
        order(MSG_ENGINE_ARM_REQUEST, 18, 2, 32'd60000, 0, 0, 0, MSG_NACK, RESULT_BAD_STATE);
        check(answer[10][31:16] == 16'd1, "told as a gap");
        order(MSG_GET_STATUS, 0, 0, 0, 0, 0, 0, MSG_STATUS_REPLY, RESULT_OK);
        order(MSG_ENGINE_ARM_REQUEST, 19, 2, 32'd60000, 0, 0, 0, MSG_ENGINE_ARM_REPLY, RESULT_OK);

        // A fault while armed, and its clearing by a frame.
        interlock_closed = 1'b0;
        cycles(50);
        interlock_closed = 1'b1;
        take_event(3, 0);
        check(!armed_state && fault_latched[3], "the fault disarms and latches");
        order(MSG_ENGINE_ARM_REQUEST, 20, 2, 32'd60000, 0, 0, 0, MSG_ENGINE_ARM_REPLY, RESULT_FAULT_LATCHED);
        order(MSG_FAULT_CLEAR_REQUEST, 21, 2, 32'd0, fault_events, 0, 0, MSG_FAULT_CLEAR_REPLY, RESULT_STALE_CONTEXT);
        check(fault_latched[3], "nobody clears what has not been seen");
        order(MSG_FAULT_CLEAR_REQUEST, 22, 2, {19'd0, fault_latched}, fault_events, 0, 0, MSG_FAULT_CLEAR_REPLY,
              RESULT_OK);
        check(fault_latched == 0 && answer[15] == 32'd0 && answer[16] == 32'd3, "cleared, disarmed");
        order(MSG_FAULT_CLEAR_REQUEST, 23, 2, 32'd8, fault_events, 0, 0, MSG_FAULT_CLEAR_REPLY, RESULT_BAD_STATE);
        dark("clearing does not arm");

        // The engine switched off again: no order by frame.
        engine_enable = 1'b0;
        cycles(20);
        order(MSG_ENGINE_ARM_REQUEST, 24, 2, 32'd60000, 0, 0, 0, MSG_NACK, RESULT_NOT_READY);
        check(!armed_state && replies_dropped == 0, "off means off");

        if (failures == 0) $display("PASS synwave_top_tb");
        else $fatal(1, "synwave_top_tb: %0d failures", failures);
        $finish;
    end
endmodule
