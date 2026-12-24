// =============================================================================
// SYNWAVE - tb/synwave_dab_eti_tx_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// From ETI(NI) to I/Q: a made-up stream (see tb/model/dab_eti_model.hpp) goes into synwave_dab_eti_tx and every output sample
// is compared with the integer model, without tolerance (not with +compare=0, for a stream the model did not make); the
// counters of the demultiplexer are compared too. The samples are also written
// to <dir>/<name>.cs16 (16-bit little-endian I then Q, 2.048 MS/s) for a receiver outside the simulation.
module synwave_dab_eti_tx_tb;
    localparam integer FRAMES = 5;
    localparam integer SAMPLES = FRAMES * 196608;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic in_valid = 1'b0;
    logic in_ready, out_valid, clipped, aligned;
    logic [7:0]  in_byte = 8'd0;
    logic [15:0] frames_used, frames_bad, frames_dropped, cifs_padded, rejected;
    logic signed [15:0] out_i, out_q;

    synwave_dab_eti_tx dut (
        .clk(clk), .rst_n(rst_n), .clear(1'b0), .tx_enable(1'b1), .in_valid(in_valid), .in_ready(in_ready), .in_byte(in_byte),
        .aligned(aligned), .frames_used(frames_used), .frames_bad(frames_bad), .frames_dropped(frames_dropped),
        .cifs_padded(cifs_padded), .rejected(rejected), .out_valid(out_valid), .out_ready(1'b1), .out_i(out_i),
        .out_q(out_q), .clipped(clipped)
    );

    always #5 clk = ~clk;

    initial begin
        #2_000_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    logic [7:0]  stream [0:(1 << 18) - 1];
    logic [31:0] samples [0:SAMPLES-1];
    integer compare = 1, length, used, bad, dropped, padded, refused, fed = 0, waited = 0, got = 0, tick = 0, capture;
    reg [2047:0] directory, name;

    always @(posedge clk) begin
        if (out_valid) begin
            if (got >= SAMPLES) $fatal(1, "more samples than expected");
            if (compare != 0 && {out_i, out_q} !== samples[got])
                $fatal(1, "sample %0d: %0d %0d, the model says %0d %0d", got, out_i, out_q,
                       $signed(samples[got][31:16]), $signed(samples[got][15:0]));
            $fwrite(capture, "%u", {out_q, out_i});
            got <= got + 1;
        end
    end

    initial begin
        if (!$value$plusargs("dir=%s", directory)) $fatal(1, "missing +dir");
        if (!$value$plusargs("stream=%s", name)) $fatal(1, "missing +stream");
        if (!$value$plusargs("bytes=%d", length) || !$value$plusargs("used=%d", used) || !$value$plusargs("bad=%d", bad)
            || !$value$plusargs("dropped=%d", dropped) || !$value$plusargs("padded=%d", padded)
            || !$value$plusargs("rejected=%d", refused)) $fatal(1, "missing counts");
        $readmemh($sformatf("%0s/%0s.hex", directory, name), stream);
        if ($value$plusargs("compare=%d", compare)) begin end
        if (compare != 0) $readmemh($sformatf("%0s/%0s_iq.hex", directory, name), samples);
        capture = $fopen($sformatf("%0s/%0s.cs16", directory, name), "wb");
        if (capture == 0) $fatal(1, "cannot write the capture");
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        while (fed < length) begin
            tick = tick + 1;
            in_valid = tick % 11 != 4;
            in_byte = stream[fed];
            #1;
            if (in_valid && in_ready) begin
                fed = fed + 1;
                waited = 0;
            end
            waited = waited + 1;
            if (waited > 10_000_000) $fatal(1, "stalled after %0d bytes", fed);
            @(negedge clk);
        end
        in_valid = 1'b0;

        waited = 0;
        while (got < SAMPLES) begin
            @(negedge clk);
            waited = waited + 1;
            if (waited > 30_000_000) $fatal(1, "stalled after %0d samples", got);
        end
        repeat (200) @(negedge clk);
        $fclose(capture);
        if (aligned !== 1'b1 || out_valid !== 1'b0 || clipped !== 1'b0) $fatal(1, "not aligned, still sending or clipped");
        if (frames_used != used || frames_bad != bad || frames_dropped != dropped || cifs_padded != padded || rejected != refused)
            $fatal(1, "used %0d bad %0d dropped %0d padded %0d rejected %0d", frames_used, frames_bad, frames_dropped,
                   cifs_padded, rejected);
        $display("%0s: %0d ETI frames used, %0d bad, %0d dropped, %0d CIFs padded, %0d sub-channels rejected, %0d samples",
                 name, frames_used, frames_bad, frames_dropped, cifs_padded, rejected, got);
        $display("PASS synwave_dab_eti_tx_tb");
        $finish;
    end
endmodule
