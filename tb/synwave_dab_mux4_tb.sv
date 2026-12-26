// =============================================================================
// SYNWAVE - tb/synwave_dab_mux4_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Four ETI(NI) streams into synwave_dab_mux4. It writes the composite I/Q (<dir>/composite.cs16, 12.288 MS/s) and, as the
// combiner takes them, the I/Q of each ensemble (<dir>/ch<c>.cs16, 2.048 MS/s), 16-bit little-endian I then Q, for the
// checks of tb/run_dab_mux4_sim.py outside the simulation. Here: the counters, no saturation and every sample made.
module synwave_dab_mux4_tb;
    localparam integer SAMPLES = 5 * 196608;          // of each ensemble
    localparam integer OUTPUTS = 6 * SAMPLES;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic run = 1'b0;
    logic sample_en = 1'b0;
    logic [3:0] in_valid = 4'd0;
    logic [3:0] in_ready, aligned, clipped;
    logic [31:0] in_byte = 32'd0;
    logic [63:0] frames_used, frames_bad, frames_dropped, cifs_padded, rejected;
    logic [191:0] phase_inc = 192'd0;
    logic out_valid;
    logic signed [15:0] out_i, out_q;
    logic [31:0] clip_count, limit_count;

    synwave_dab_mux4 dut (
        .clk(clk), .rst_n(rst_n), .clear(1'b0), .in_valid(in_valid), .in_ready(in_ready), .in_byte(in_byte),
        .aligned(aligned), .frames_used(frames_used), .frames_bad(frames_bad), .frames_dropped(frames_dropped),
        .cifs_padded(cifs_padded), .rejected(rejected), .clipped(clipped), .safe_ok(1'b1), .run(run),
        .sum_gain(18'd131072), .channel_enable(4'hF), .gain({4{18'd65536}}), .phase_inc(phase_inc), .sample_en(sample_en),
        .out_valid(out_valid), .out_i(out_i), .out_q(out_q), .clip_count(clip_count), .limit_count(limit_count)
    );

    always #5 clk = ~clk;

    initial begin
        #2_000_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    logic [7:0] stream0 [0:(1 << 18) - 1], stream1 [0:(1 << 18) - 1], stream2 [0:(1 << 18) - 1], stream3 [0:(1 << 18) - 1];
    integer length0, length1, length2, length3;
    integer length [0:3], fed [0:3], taken [0:3], capture [0:3];
    integer composite, got = 0, tick = 0, waited = 0, c;
    reg [2047:0] directory;
    logic [47:0] word;

    function automatic logic [7:0] next_byte(input integer n);
        case (n)
            0: next_byte = stream0[fed[0]];
            1: next_byte = stream1[fed[1]];
            2: next_byte = stream2[fed[2]];
            default: next_byte = stream3[fed[3]];
        endcase
    endfunction

    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : tap
            always @(posedge clk) begin
                if (dut.base_valid[g] && dut.base_ready[g]) begin
                    $fwrite(capture[g], "%u", {dut.base_q[g*16 +: 16], dut.base_i[g*16 +: 16]});
                    taken[g] = taken[g] + 1;
                end
            end
        end
    endgenerate

    always @(posedge clk) begin
        if (out_valid) begin
            if (got >= OUTPUTS) $fatal(1, "more samples than expected");
            $fwrite(composite, "%u", {out_q, out_i});
            got = got + 1;
            waited = 0;
        end
    end

    initial begin
        if (!$value$plusargs("dir=%s", directory)) $fatal(1, "missing +dir");
        // A plusarg can only be read into a variable, not into a word of an array.
        if (!$value$plusargs("bytes0=%d", length0) || !$value$plusargs("bytes1=%d", length1)
            || !$value$plusargs("bytes2=%d", length2) || !$value$plusargs("bytes3=%d", length3)) $fatal(1, "missing +bytes");
        length[0] = length0;
        length[1] = length1;
        length[2] = length2;
        length[3] = length3;
        if (!$value$plusargs("inc0=%h", word)) $fatal(1, "missing +inc0");
        phase_inc[0 +: 48] = word;
        if (!$value$plusargs("inc1=%h", word)) $fatal(1, "missing +inc1");
        phase_inc[48 +: 48] = word;
        if (!$value$plusargs("inc2=%h", word)) $fatal(1, "missing +inc2");
        phase_inc[96 +: 48] = word;
        if (!$value$plusargs("inc3=%h", word)) $fatal(1, "missing +inc3");
        phase_inc[144 +: 48] = word;
        $readmemh($sformatf("%0s/mux0.hex", directory), stream0);
        $readmemh($sformatf("%0s/mux1.hex", directory), stream1);
        $readmemh($sformatf("%0s/mux2.hex", directory), stream2);
        $readmemh($sformatf("%0s/mux3.hex", directory), stream3);
        for (c = 0; c < 4; c = c + 1) begin
            fed[c] = 0;
            taken[c] = 0;
            capture[c] = $fopen($sformatf("%0s/ch%0d.cs16", directory, c), "wb");
            if (capture[c] == 0) $fatal(1, "cannot write a capture");
        end
        composite = $fopen($sformatf("%0s/composite.cs16", directory), "wb");
        if (composite == 0) $fatal(1, "cannot write the composite");
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        repeat (4) @(negedge clk);
        run = 1'b1;

        while (got < OUTPUTS) begin
            tick = tick + 1;
            sample_en = tick % 13 != 6;
            for (c = 0; c < 4; c = c + 1) begin
                in_valid[c] = fed[c] < length[c] && tick % 11 != 4 + c;
                in_byte[c*8 +: 8] = next_byte(c);
            end
            #1;
            for (c = 0; c < 4; c = c + 1) if (in_valid[c] && in_ready[c]) fed[c] = fed[c] + 1;
            waited = waited + 1;
            if (waited > 20_000_000) $fatal(1, "stalled after %0d samples", got);
            @(negedge clk);
        end
        sample_en = 1'b0;
        repeat (200) @(negedge clk);
        for (c = 0; c < 4; c = c + 1) begin
            if (taken[c] != SAMPLES || fed[c] != length[c]) $fatal(1, "ensemble %0d: %0d samples, %0d bytes", c, taken[c], fed[c]);
            if (frames_used[c*16 +: 16] != 20 || frames_bad[c*16 +: 16] != 0 || frames_dropped[c*16 +: 16] != 0
                || cifs_padded[c*16 +: 16] != 0 || rejected[c*16 +: 16] != 0)
                $fatal(1, "ensemble %0d: used %0d bad %0d dropped %0d padded %0d rejected %0d", c, frames_used[c*16 +: 16],
                       frames_bad[c*16 +: 16], frames_dropped[c*16 +: 16], cifs_padded[c*16 +: 16], rejected[c*16 +: 16]);
            $fclose(capture[c]);
        end
        $fclose(composite);
        if (aligned !== 4'hF || clipped !== 4'h0 || clip_count !== 32'd0 || limit_count !== 32'd0)
            $fatal(1, "aligned %b clipped %b, %0d and %0d saturations", aligned, clipped, clip_count, limit_count);
        $display("four ensembles, %0d samples each, %0d composite samples, no saturation", SAMPLES, got);
        $display("PASS synwave_dab_mux4_tb");
        $finish;
    end
endmodule
