// =============================================================================
// SYNWAVE - rtl/synwave_dab_ofdm.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// DAB transmission mode I OFDM modulator (ETSI EN 300 401): one transmission frame per `start`.
// Null symbol, phase reference symbol and 75 symbols of pi/4 D-QPSK with frequency interleaving, 2048-point IFFT and a
// guard interval of 504 samples: 196 608 samples at 2.048 MS/s. Time interleaving, coding and TII are not here.
// Input: for each of the 75 symbols, 1536 pairs of bits in the order n = 0..1535, din[0] = p(n), din[1] = p(n+1536).
// Output: I/Q with a valid/ready handshake; the caller paces it. Two output buffers let one symbol be sent while the next
// is computed (about 40 000 clocks per symbol). Scale: 128 per carrier of unit amplitude (OUT_SHIFT = 8), saturated.
// I/Q are zero unless `tx_enable` is 1; the frame keeps its timing while muted.
module synwave_dab_ofdm #(
    parameter PHASE_REF = "rtl/synwave_dab_phase_ref.hex",
    parameter TWIDDLES = "rtl/synwave_dab_twiddle.hex",
    parameter OUT_SHIFT = 8
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               tx_enable,
    input  logic               start,
    output logic               busy,
    input  logic               din_valid,
    output logic               din_ready,
    input  logic        [1:0]  din,
    output logic               out_valid,
    input  logic               out_ready,
    output logic signed [15:0] out_i,
    output logic signed [15:0] out_q,
    output logic               clipped
);
    localparam W = 28;
    localparam logic [11:0] NULL_LAST = 12'd2655;
    localparam logic [11:0] SYMBOL_LAST = 12'd2551;
    localparam logic [6:0] LAST_SYMBOL = 7'd75;  // 0 is the phase reference

    logic [1:0]  phase_ref [0:2047];  // by FFT bin, in quarters of a turn
    logic [35:0] twiddle [0:1023];    // {cos, sin} of 2 pi n / 2048 in Q1.16
    initial $readmemh(PHASE_REF, phase_ref);
    initial $readmemh(TWIDDLES, twiddle);

    logic [2:0] carrier [0:2047];     // by FFT bin, in eighths of a turn
    logic signed [W-1:0] mem_re [0:2047], mem_im [0:2047];
    logic [31:0] frame_mem [0:4095];  // two symbols of {I, Q}
    logic [1:0]  bank_full;

    typedef enum logic [2:0] {IDLE, PHASE, MAP, FILL, READ, MULTIPLY, WRITE, COPY} producer_t;
    producer_t state;

    logic [6:0]  symbol;
    logic [10:0] index;      // phase load, interleaver step, fill and copy
    logic [10:0] perm;       // interleaver: perm(i) = 13 perm(i-1) + 511 mod 2048
    logic [3:0]  stage;
    logic [9:0]  butterfly;
    logic        fill_bank;

    wire used_perm = perm >= 11'd256 && perm <= 11'd1792 && perm != 11'd1024;
    wire [10:0] perm_bin = perm + 11'd1024;  // k = perm - 1024, as an FFT bin
    wire [10:0] perm_next = perm * 4'd13 + 11'd511;
    wire [2:0] dibit_step = din == 2'b00 ? 3'd1 : din == 2'b01 ? 3'd3 : din == 2'b11 ? 3'd5 : 3'd7;

    assign din_ready = state == MAP && used_perm;

    wire index_used = (index >= 11'd1 && index <= 11'd768) || index >= 11'd1280;

    // The FFT takes its input in bit-reversed order.
    wire [10:0] reversed = {index[0], index[1], index[2], index[3], index[4], index[5], index[6], index[7], index[8], index[9], index[10]};

    // The constellation: amplitude 2^15 at eight angles.
    function automatic logic signed [W-1:0] point(input logic [2:0] p);
        case (p)
            3'd0: point = 32768;
            3'd1, 3'd7: point = 23170;
            3'd2, 3'd6: point = 0;
            3'd3, 3'd5: point = -23170;
            default: point = -32768;
        endcase
    endfunction

    // Butterfly addresses of a radix-2 decimation-in-time pass: stage 0..10, span 2^stage.
    wire [10:0] span = 11'd1 << stage;
    wire [10:0] low_bits = {1'b0, butterfly} & (span - 11'd1);
    wire [10:0] address_a = (({1'b0, butterfly} & ~(span - 11'd1)) << 1) | low_bits;
    wire [10:0] address_b = address_a | span;
    wire [9:0]  twiddle_index = low_bits[9:0] << (4'd10 - stage);

    logic signed [W-1:0] a_re, a_im, b_re, b_im, t_re, t_im;
    logic signed [17:0] w_re, w_im;

    wire signed [W+18:0] product_re = b_re * w_re - b_im * w_im;
    wire signed [W+18:0] product_im = b_re * w_im + b_im * w_re;

    function automatic logic signed [15:0] scale(input logic signed [W-1:0] x);
        logic signed [W-1:0] rounded;
        rounded = (x + (28'sd1 <<< (OUT_SHIFT - 1))) >>> OUT_SHIFT;
        if (rounded > 28'sd32767) scale = 16'sd32767;
        else if (rounded < -28'sd32767) scale = -16'sd32767;
        else scale = rounded[15:0];
    endfunction

    function automatic logic over(input logic signed [W-1:0] x);
        logic signed [W-1:0] rounded;
        rounded = (x + (28'sd1 <<< (OUT_SHIFT - 1))) >>> OUT_SHIFT;
        over = rounded > 28'sd32767 || rounded < -28'sd32767;
    endfunction

    // Consumer side.
    logic        frame_on, in_null, read_bank;
    logic [11:0] count;
    logic [6:0]  sent;
    logic [31:0] sample;

    wire [11:0] wide_index = count < 12'd504 ? count + 12'd1544 : count - 12'd504;
    wire [10:0] read_index = wide_index[10:0];
    wire have = frame_on && (in_null || bank_full[read_bank]);
    wire advance = !out_valid || out_ready;
    wire release_bank = advance && have && !in_null && count == SYMBOL_LAST;

    assign busy = frame_on || state != IDLE || out_valid;
    assign out_i = tx_enable && out_valid ? $signed(sample[31:16]) : 16'sd0;
    assign out_q = tx_enable && out_valid ? $signed(sample[15:0]) : 16'sd0;

    wire accept = start && !busy;
    wire fill_done = state == COPY && index == 11'd2047;

    always_ff @(posedge clk) begin
        if (state == FILL) begin
            mem_re[reversed] <= index_used ? point(carrier[index]) : 28'sd0;
            mem_im[reversed] <= index_used ? point(carrier[index] - 3'd2) : 28'sd0;
        end
        if (state == READ) begin
            a_re <= mem_re[address_a];
            a_im <= mem_im[address_a];
            b_re <= mem_re[address_b];
            b_im <= mem_im[address_b];
            {w_re, w_im} <= twiddle[twiddle_index];
        end
        if (state == MULTIPLY) begin
            t_re <= (product_re + 32768) >>> 16;
            t_im <= (product_im + 32768) >>> 16;
        end
        if (state == WRITE) begin
            mem_re[address_a] <= a_re + t_re;
            mem_im[address_a] <= a_im + t_im;
            mem_re[address_b] <= a_re - t_re;
            mem_im[address_b] <= a_im - t_im;
        end
        if (state == PHASE) carrier[index] <= {phase_ref[index], 1'b0};
        if (din_ready && din_valid) carrier[perm_bin] <= carrier[perm_bin] + dibit_step;
        if (state == COPY && !bank_full[fill_bank]) frame_mem[{fill_bank, index}] <= {scale(mem_re[index]), scale(mem_im[index])};
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            symbol <= 7'd0;
            index <= 11'd0;
            perm <= 11'd0;
            stage <= 4'd0;
            butterfly <= 10'd0;
            fill_bank <= 1'b0;
            clipped <= 1'b0;
        end else begin
            case (state)
                IDLE: if (accept) begin
                    state <= PHASE;
                    symbol <= 7'd0;
                    index <= 11'd0;
                    fill_bank <= 1'b0;
                end
                PHASE: begin
                    index <= index + 11'd1;
                    if (index == 11'd2047) state <= FILL;
                end
                MAP: if (!used_perm || din_valid) begin
                    perm <= perm_next;
                    index <= index + 11'd1;
                    if (index == 11'd2047) state <= FILL;
                end
                FILL: begin
                    index <= index + 11'd1;
                    if (index == 11'd2047) begin
                        state <= READ;
                        stage <= 4'd0;
                        butterfly <= 10'd0;
                    end
                end
                READ: state <= MULTIPLY;
                MULTIPLY: state <= WRITE;
                WRITE: begin
                    butterfly <= butterfly + 10'd1;
                    state <= READ;
                    if (butterfly == 10'd1023) begin
                        stage <= stage + 4'd1;
                        if (stage == 4'd10) begin
                            state <= COPY;
                            index <= 11'd0;
                        end
                    end
                end
                COPY: if (!bank_full[fill_bank]) begin
                    index <= index + 11'd1;
                    if (over(mem_re[index]) || over(mem_im[index])) clipped <= 1'b1;
                    if (index == 11'd2047) begin
                        fill_bank <= ~fill_bank;
                        symbol <= symbol + 7'd1;
                        perm <= 11'd0;
                        if (symbol == LAST_SYMBOL) state <= IDLE;
                        else state <= MAP;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bank_full <= 2'b00;
            frame_on <= 1'b0;
            in_null <= 1'b0;
            read_bank <= 1'b0;
            count <= 12'd0;
            sent <= 7'd0;
            sample <= 32'd0;
            out_valid <= 1'b0;
        end else begin
            if (fill_done && !bank_full[fill_bank]) bank_full[fill_bank] <= 1'b1;
            if (release_bank) bank_full[read_bank] <= 1'b0;
            if (accept) begin
                frame_on <= 1'b1;
                in_null <= 1'b1;
                read_bank <= 1'b0;
                count <= 12'd0;
                sent <= 7'd0;
            end
            if (advance) begin
                out_valid <= have;
                if (have) begin
                    sample <= in_null ? 32'd0 : frame_mem[{read_bank, read_index}];
                    count <= count + 12'd1;
                    if (in_null && count == NULL_LAST) begin
                        in_null <= 1'b0;
                        count <= 12'd0;
                    end
                    if (release_bank) begin
                        count <= 12'd0;
                        read_bank <= ~read_bank;
                        sent <= sent + 7'd1;
                        if (sent == LAST_SYMBOL) frame_on <= 1'b0;
                    end
                end
            end
        end
    end
endmodule
