// =============================================================================
// SYNWAVE - tb/synwave_jesd_tx_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// A receiver in the testbench: SYSREF and SYNC~, code group synchronisation, the lane alignment sequence and the data, word
// by word against the integer model, and the samples read back through a descrambler. Then a short and a long SYNC~ pulse,
// the mute and a SYSREF out of place.
module synwave_jesd_tx_tb;
    localparam integer WORDS = 8000;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic sysref = 1'b0;
    logic sync_n = 1'b0;
    logic mute = 1'b0;
    logic [47:0] in_i = 48'd0, in_q = 48'd0;
    logic in_ready, link_up, sysref_error;
    logic [95:0] lane_data;
    logic [11:0] lane_k;
    logic [15:0] resyncs, error_reports;

    synwave_jesd_tx dut (
        .clk(clk), .rst_n(rst_n), .sysref(sysref), .sync_n(sync_n), .mute(mute), .in_i(in_i), .in_q(in_q), .in_ready(in_ready),
        .lane_data(lane_data), .lane_k(lane_k), .link_up(link_up), .sysref_error(sysref_error), .resyncs(resyncs),
        .error_reports(error_reports)
    );

    always #5 clk = ~clk;

    initial begin
        #2_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    // SYSREF every two multiframes; `stray` adds one out of place.
    integer ticks = 0;
    logic stray = 1'b0;
    always @(negedge clk) begin
        ticks <= ticks + 1;
        sysref <= ticks % 64 < 4 || (stray && ticks % 64 >= 20 && ticks % 64 < 24);
    end

    logic [107:0] ilas [0:127];
    logic [107:0] data [0:WORDS-1];
    logic [95:0]  samples [0:WORDS-1];
    logic [14:0]  descrambler [0:2];
    logic [95:0]  plain;
    integer t, waited;
    reg [2047:0] directory;

    task descramble;
        integer l, b;
        begin
            for (l = 0; l < 3; l = l + 1) begin
                for (b = 31; b >= 0; b = b - 1) begin
                    // The first octet of a lane is in bits 7..0 of the word; bits go most significant first.
                    plain[32*l + b] = lane_data[32*l + 8*(3 - b/8) + b%8] ^ descrambler[l][13] ^ descrambler[l][14];
                    descrambler[l] = {descrambler[l][13:0], lane_data[32*l + 8*(3 - b/8) + b%8]};
                end
            end
        end
    endtask

    // Lane 0 carries I0 I1, lane 1 I2 Q0, lane 2 Q1 Q2, the first in the upper half of `plain`.
    function automatic logic [95:0] received(input logic [95:0] p);
        received = {p[63:48], p[15:0], p[31:16], p[79:64], p[95:80], p[47:32]};  // I2 I1 I0 Q2 Q1 Q0
    endfunction

    task expect_commas(input string what);
        if (lane_data !== {12{8'hBC}} || lane_k !== 12'hFFF || link_up !== 1'b0 || in_ready !== 1'b0)
            $fatal(1, "%s: %h %h", what, lane_k, lane_data);
    endtask

    task alignment(input string what);
        integer c;
        begin
            waited = 0;
            while (lane_k === 12'hFFF) begin
                expect_commas(what);
                @(negedge clk);
                waited = waited + 1;
                if (waited > 100) $fatal(1, "%s: no lane alignment sequence", what);
            end
            for (c = 0; c < 128; c = c + 1) begin
                if ({lane_k, lane_data} !== ilas[c])
                    $fatal(1, "%s: word %0d of the alignment is %h, the model says %h", what, c, {lane_k, lane_data}, ilas[c]);
                if (link_up !== 1'b0) $fatal(1, "%s: link up during alignment", what);
                @(negedge clk);
            end
            if (link_up !== 1'b1 || in_ready !== 1'b1) $fatal(1, "%s: no data after alignment", what);
            descrambler[0] = 15'h7F80;
            descrambler[1] = 15'h7F80;
            descrambler[2] = 15'h7F80;
        end
    endtask

    initial begin
        if (!$value$plusargs("dir=%s", directory)) $fatal(1, "missing +dir");
        $readmemh($sformatf("%0s/jesd_ilas.hex", directory), ilas);
        $readmemh($sformatf("%0s/jesd_data.hex", directory), data);
        $readmemh($sformatf("%0s/jesd_samples.hex", directory), samples);
        repeat (6) @(negedge clk);
        if (lane_data !== 96'd0 || lane_k !== 12'd0) $fatal(1, "lanes not quiet in reset");
        rst_n = 1'b1;
        waited = 0;
        while (lane_k !== 12'hFFF) begin
            @(negedge clk);
            waited = waited + 1;
            if (waited > 200) $fatal(1, "no code group synchronisation after SYSREF");
        end
        repeat (100) begin
            expect_commas("before SYNC~");
            @(negedge clk);
        end
        sync_n = 1'b1;
        alignment("start");
        for (t = 0; t < WORDS; t = t + 1) begin
            {in_i, in_q} = samples[t];
            #1;
            if ({lane_k, lane_data} !== data[t])
                $fatal(1, "data word %0d is %h, the model says %h", t, {lane_k, lane_data}, data[t]);
            descramble;
            if (received(plain) !== samples[t]) $fatal(1, "data word %0d does not give its samples back", t);
            @(negedge clk);
        end

        sync_n = 1'b0;  // a short pulse is an error report
        repeat (2) @(negedge clk);
        sync_n = 1'b1;
        repeat (2) @(negedge clk);
        if (link_up !== 1'b1 || error_reports !== 16'd1 || resyncs !== 16'd0) $fatal(1, "short SYNC~ pulse");
        sync_n = 1'b0;
        repeat (8) @(negedge clk);
        expect_commas("long SYNC~ pulse");
        if (resyncs !== 16'd1) $fatal(1, "%0d resynchronisations", resyncs);
        sync_n = 1'b1;
        alignment("after a resynchronisation");

        mute = 1'b1;
        for (t = 0; t < 64; t = t + 1) begin
            {in_i, in_q} = samples[t];
            #1;
            descramble;
            if (plain !== 96'd0) $fatal(1, "not silent while muted");
            @(negedge clk);
        end

        if (sysref_error !== 1'b0) $fatal(1, "SYSREF in place counted as an error");
        stray = 1'b1;
        repeat (128) @(negedge clk);
        if (sysref_error !== 1'b1 || link_up !== 1'b0 || lane_data !== 96'd0 || lane_k !== 12'd0)
            $fatal(1, "a SYSREF out of place does not drop the link");
        stray = 1'b0;
        repeat (128) @(negedge clk);
        if (link_up !== 1'b0 || lane_k !== 12'd0) $fatal(1, "the link came back without a reset");
        $display("%0d data words equal to the model", WORDS);
        $display("PASS synwave_jesd_tx_tb");
        $finish;
    end
endmodule
