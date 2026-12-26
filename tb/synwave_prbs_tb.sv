// =============================================================================
// SYNWAVE - tb/synwave_prbs_tb.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// synwave_prbs_gen against the recurrence of the two polynomials written bit by bit, and synwave_prbs_check on its words:
// lock, exact count of injected errors, a dead line, loss of the lock and lock again.
module synwave_prbs_tb;
    localparam integer BITS = 32 * 2100;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic clear = 1'b1, sel15 = 1'b0, next = 1'b0, check_clear = 1'b1, check_valid = 1'b0;
    logic [31:0] word, check_word = 32'd0;
    logic locked;
    logic [31:0] words_checked, error_bits;
    logic [15:0] sync_losses;

    synwave_prbs_gen generator (
        .clk(clk), .rst_n(rst_n), .clear(clear), .sel15(sel15), .next(next), .word(word)
    );
    synwave_prbs_check check_unit (
        .clk(clk), .rst_n(rst_n), .clear(check_clear), .sel15(sel15), .in_valid(check_valid), .in_word(check_word),
        .locked(locked), .words_checked(words_checked), .error_bits(error_bits), .sync_losses(sync_losses)
    );

    always #5 clk = ~clk;

    initial begin
        #10_000_000;
        $fatal(1, "watchdog: the testbench did not finish");
    end

    logic bits [0:BITS-1];
    integer n, w, b, order, tap, period, ones, injected, mode, k;

    // One word to the checker, `flip` with the bits to spoil.
    task give(input logic [31:0] value);
        check_word = value;
        check_valid = 1'b1;
        @(negedge clk);
        check_valid = 1'b0;
    endtask

    // The next word of the generator, spoiled with `flip`; `dead` puts zeros on the line instead.
    task send(input logic [31:0] flip, input logic dead);
        next = 1'b1;
        check_word = dead ? 32'd0 : word ^ flip;
        check_valid = 1'b1;
        @(negedge clk);
        next = 1'b0;
        check_valid = 1'b0;
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        for (mode = 0; mode < 2; mode = mode + 1) begin
            sel15 = mode;
            order = mode ? 15 : 7;
            tap = mode ? 14 : 6;
            period = (1 << order) - 1;
            clear = 1'b1;
            check_clear = 1'b1;
            @(negedge clk);
            clear = 1'b0;
            check_clear = 1'b0;

            // The reference: a(n) = a(n - order) xor a(n - tap), after `order` ones.
            for (n = 0; n < BITS; n = n + 1)
                bits[n] = (n < order ? 1'b1 : bits[n - order]) ^ (n < tap ? 1'b1 : bits[n - tap]);
            // Ones in one period: 2^(order - 1).
            if (mode == 0) begin
                ones = 0;
                for (n = 0; n < period; n = n + 1) begin
                    ones = ones + bits[n];
                    if (bits[n] !== bits[n + period]) $fatal(1, "PRBS%0d does not repeat", order);
                end
                if (ones != 64) $fatal(1, "PRBS7: %0d ones in a period", ones);
            end
            for (w = 0; w < 2000; w = w + 1) begin
                for (b = 0; b < 32; b = b + 1)
                    if (word[31 - b] !== bits[32 * w + b]) $fatal(1, "PRBS%0d word %0d bit %0d", order, w, b);
                send(32'd0, 1'b0);
                if (w < 4 && locked !== 1'b0) $fatal(1, "locked after %0d words", w + 1);
                if (w >= 4 && locked !== 1'b1) $fatal(1, "not locked after %0d words", w + 1);
            end
            if (words_checked != 1995 || error_bits != 0 || sync_losses != 0)
                $fatal(1, "clean: %0d words, %0d errors, %0d losses", words_checked, error_bits, sync_losses);

            // Single wrong bits, and two bad words, which is one less than a loss: each counted once.
            injected = 0;
            for (k = 0; k < 32; k = k + 1) begin
                send(32'd1 << k, 1'b0);
                send(32'd0, 1'b0);
                injected = injected + 1;
            end
            send(32'hFFFFFFFF, 1'b0);
            send(32'h000FFFFF, 1'b0);
            send(32'd0, 1'b0);
            injected = injected + 52;
            if (error_bits != injected || sync_losses != 0 || locked !== 1'b1)
                $fatal(1, "%0d errors counted, %0d injected, %0d losses", error_bits, injected, sync_losses);

            // The line dies: the lock is lost once and never comes back on zeros.
            for (k = 0; k < 200; k = k + 1) send(32'd0, 1'b1);
            if (locked !== 1'b0 || sync_losses != 1) $fatal(1, "dead line: locked %b, %0d losses", locked, sync_losses);
            // It comes back.
            for (k = 0; k < 8; k = k + 1) send(32'd0, 1'b0);
            if (locked !== 1'b1 || sync_losses != 1) $fatal(1, "no lock after the line came back");

            // A dead or stuck line from the start never locks.
            check_clear = 1'b1;
            @(negedge clk);
            check_clear = 1'b0;
            for (k = 0; k < 20; k = k + 1) give(32'd0);
            for (k = 0; k < 20; k = k + 1) give(32'hFFFFFFFF);
            if (locked !== 1'b0 || words_checked != 0) $fatal(1, "locked on a stuck line");
        end
        $display("PRBS7 and PRBS15 equal to their recurrence; every injected error counted once; no lock on a stuck line");
        $display("PASS synwave_prbs_tb");
        $finish;
    end
endmodule
