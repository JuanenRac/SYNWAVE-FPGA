// =============================================================================
// SYNWAVE - tb/synwave_frame_check_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Sends the frame of +frame (one byte per line in hex, +bytes of them) twice, the second time with idle clocks between
// bytes, and compares what the checker says with the plusargs. With +flip it also changes every single bit in turn and
// expects each of them to be dropped. tb/run_frame_sim.py makes the files from tb/vectors/frame-vectors.txt.
module synwave_frame_check_tb;
    logic clk = 1'b0, rst_n = 1'b0, in_valid = 1'b0, in_last = 1'b0;
    logic [7:0] in_data = 8'd0;
    logic done, answerable;
    logic [15:0] result, message_type, flags;
    logic [31:0] sequence_number, transaction_id, generation;
    logic [63:0] boot_id;

    synwave_frame_check dut (.*);

    always #5 clk = ~clk;

    logic [7:0] bytes [0:8191];
    string file;
    int length, want_result, want_answerable, want_type, want_flags, flip, failures;
    logic [63:0] want_sequence, want_transaction, want_boot, want_generation;

    task automatic send(input int gaps, input int bit_to_flip);
        for (int i = 0; i < length; i = i + 1) begin
            @(negedge clk);
            in_valid = 1'b1;
            in_data = bytes[i];
            if (bit_to_flip >= 0 && i == bit_to_flip / 8) in_data[bit_to_flip % 8] = ~in_data[bit_to_flip % 8];
            in_last = i == length - 1;
            if (gaps != 0 && i % 3 == 0 && i != length - 1) begin
                @(negedge clk);
                in_valid = 1'b0;
                in_data = 8'hA5;
            end
        end
        @(negedge clk);
        in_valid = 1'b0;
        in_last = 1'b0;
        if (!done) begin
            $display("FAIL no answer");
            failures = failures + 1;
        end
    endtask

    task automatic compare(input string what);
        if (result != want_result || answerable != want_answerable[0]) begin
            $display("FAIL %s: result %0d answerable %0d, expected %0d and %0d", what, result, answerable,
                     want_result, want_answerable);
            failures = failures + 1;
        end else if (want_result == 0 && (message_type != want_type || flags != want_flags
                     || sequence_number != want_sequence[31:0] || transaction_id != want_transaction[31:0]
                     || boot_id != want_boot || generation != want_generation[31:0])) begin
            $display("FAIL %s: the header fields differ", what);
            failures = failures + 1;
        end
    endtask

    initial begin
        #2_000_000 $fatal(1, "the testbench did not finish");
    end

    initial begin
        failures = 0;
        if (!$value$plusargs("frame=%s", file)) $fatal(1, "no +frame");
        if (!$value$plusargs("bytes=%d", length)) $fatal(1, "no +bytes");
        if (!$value$plusargs("result=%d", want_result)) $fatal(1, "no +result");
        if (!$value$plusargs("answerable=%d", want_answerable)) $fatal(1, "no +answerable");
        if (!$value$plusargs("type=%d", want_type)) $fatal(1, "no +type");
        if (!$value$plusargs("flags=%d", want_flags)) $fatal(1, "no +flags");
        if (!$value$plusargs("sequence=%h", want_sequence)) $fatal(1, "no +sequence");
        if (!$value$plusargs("transaction=%h", want_transaction)) $fatal(1, "no +transaction");
        if (!$value$plusargs("boot=%h", want_boot)) $fatal(1, "no +boot");
        if (!$value$plusargs("generation=%h", want_generation)) $fatal(1, "no +generation");
        if (!$value$plusargs("flip=%d", flip)) flip = 0;
        $readmemh(file, bytes, 0, length - 1);
        repeat (3) @(negedge clk);
        rst_n = 1'b1;

        send(0, -1);
        compare("back to back");
        send(1, -1);
        compare("with idle clocks");
        if (flip != 0)
            for (int bit_number = 0; bit_number < length * 8; bit_number = bit_number + 1) begin
                send(0, bit_number);
                if (result == 0 || answerable) begin
                    $display("FAIL bit %0d changed and the frame was taken", bit_number);
                    failures = failures + 1;
                end
            end
        if (failures != 0) $fatal(1, "synwave_frame_check_tb failed");
        $display("PASS synwave_frame_check_tb");
        $finish;
    end
endmodule
