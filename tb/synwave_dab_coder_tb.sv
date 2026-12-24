// =============================================================================
// SYNWAVE - tb/synwave_dab_coder_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Every combination of kind, level and bit rate of the puncturing profile, and a set of codewords bit for bit, against the
// integer model (tb/model/dab_vectors.cpp writes the files), with both sides holding back now and then.
module synwave_dab_coder_tb;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic start = 1'b0;
    logic in_valid = 1'b0;
    logic out_ready = 1'b0;
    logic busy, in_ready, out_valid, out_bit, out_last, supported;
    logic [1:0]  kind = 2'd0;
    logic [2:0]  level = 3'd0;
    logic [7:0]  n = 8'd0, in_byte = 8'd0;
    logic [11:0] l1, l2, l3, l4;
    logic [4:0]  pi1, pi2, pi3, pi4;
    logic [3:0]  padding;
    logic [16:0] output_bits;

    synwave_dab_profile profile (
        .kind(kind), .level(level), .n(n), .supported(supported), .l1(l1), .l2(l2), .l3(l3), .l4(l4), .pi1(pi1), .pi2(pi2),
        .pi3(pi3), .pi4(pi4), .padding(padding), .output_bits(output_bits)
    );
    synwave_dab_coder dut (
        .clk(clk), .rst_n(rst_n), .start(start), .l1(l1), .l2(l2), .l3(l3), .l4(l4), .pi1(pi1), .pi2(pi2),
        .pi3(pi3), .pi4(pi4), .padding(padding), .busy(busy), .in_valid(in_valid),
        .in_ready(in_ready), .in_byte(in_byte), .out_valid(out_valid), .out_ready(out_ready), .out_bit(out_bit),
        .out_last(out_last)
    );

    always #5 clk = ~clk;

    initial begin
        #100_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    logic [69:0] profiles [0:8191];
    logic [27:0] cases [0:63];
    logic [7:0]  bytes [0:65535];
    logic        bits [0:524287];
    integer count, c, i, at_byte = 0, at_bit = 0, fed, got, wanted_bytes, wanted_bits, ticks = 0, waited;
    reg [2047:0] directory;

    initial begin
        if (!$value$plusargs("dir=%s", directory)) $fatal(1, "missing +dir");
        if (!$value$plusargs("cases=%d", count)) $fatal(1, "missing +cases");
        $readmemh($sformatf("%0s/profiles.hex", directory), profiles);
        $readmemh($sformatf("%0s/coder_cases.hex", directory), cases);
        $readmemh($sformatf("%0s/coder_bytes.hex", directory), bytes);
        $readmemh($sformatf("%0s/coder_bits.hex", directory), bits);

        for (i = 0; i < 8192; i = i + 1) begin
            kind = i[12:11];
            level = i[10:8];
            n = i[7:0];
            #1;
            if (supported !== profiles[i][69] || {l1, l2, l3, l4} !== profiles[i][68:21] || padding !== profiles[i][20:17] ||
                output_bits !== profiles[i][16:0])
                $fatal(1, "profile kind %0d level %0d n %0d: %b %0d %0d %0d", kind, level, n, supported, l1, l2, output_bits);
        end

        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        for (c = 0; c < count; c = c + 1) begin
            {kind, level, n} = cases[c][12:0];
            wanted_bytes = cases[c][25:13];
            #1;
            if (supported !== 1'b1) $fatal(1, "case %0d is not supported", c);
            wanted_bits = output_bits;
            start = 1'b1;
            @(negedge clk);
            start = 1'b0;
            fed = 0;
            got = 0;
            waited = 0;
            while (got < wanted_bits) begin
                ticks = ticks + 1;
                in_valid = fed < wanted_bytes && ticks % 11 != 4;
                in_byte = bytes[at_byte + fed];
                out_ready = ticks % 5 != 2;
                #1;
                if (out_valid && out_ready) begin
                    if (out_bit !== bits[at_bit + got])
                        $fatal(1, "case %0d, bit %0d is %b", c, got, out_bit);
                    if (out_last !== (got == wanted_bits - 1)) $fatal(1, "case %0d: out_last at bit %0d", c, got);
                    got = got + 1;
                    waited = 0;
                end else waited = waited + 1;
                if (waited > 1000) $fatal(1, "case %0d stalled after %0d bits", c, got);
                if (in_valid && in_ready) fed = fed + 1;
                @(negedge clk);
            end
            in_valid = 1'b0;
            if (fed != wanted_bytes || busy !== 1'b0 || out_valid !== 1'b0) $fatal(1, "case %0d did not end", c);
            at_byte = at_byte + wanted_bytes;
            at_bit = at_bit + wanted_bits;
        end
        $display("8192 profiles and %0d codewords, %0d bits", count, at_bit);
        $display("PASS synwave_dab_coder_tb");
        $finish;
    end
endmodule
