// =============================================================================
// SYNWAVE - rtl/synwave_safety_latch.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Latched safety faults, in their own fixed clock. `cfg_rst_n` is the configuration of the FPGA and nothing else: a reset of
// the host bus does not reach this module, so the causes, the first fault and its time survive it. Each cause arrives
// already filtered, 1 = present; a pulse at least one `clk` period long is latched. `safe_ok` drops at once with any
// cause, without waiting for the clock, and stays down while anything is latched. It only takes away: it never enables RF.
// The latch is cleared by a request that cites what the operator saw: every latched bit and the number of the last event.
// It is refused while a cause is still present, without mute read back, or with a fault the request did not cite.
// Which cause each bit is, is decided by the design that instantiates the module. Checked in simulation only.
module synwave_safety_latch #(
    parameter int N_CAUSES = 8
) (
    input  logic                clk,
    input  logic                cfg_rst_n,
    input  logic [N_CAUSES-1:0] cause,
    input  logic [3:0]          state,          // state of the transmitter, kept with the first fault
    input  logic                muted,          // mute read back
    input  logic                clear_req,      // one `clk` pulse
    input  logic [N_CAUSES-1:0] clear_bits,     // latched bits the operator has seen
    input  logic [31:0]         clear_event,    // number of the last event the operator has seen
    output logic                clear_done,     // one `clk` pulse with `clear_result`
    output logic [1:0]          clear_result,
    output logic                safe_ok,        // 1 = nothing present and nothing latched
    output logic                summary,        // registered "something is latched", a level
    output logic [N_CAUSES-1:0] latched,
    output logic [31:0]         event_count,
    output logic                first_valid,
    output logic [4:0]          first_cause,    // lowest bit number among those of the first event
    output logic [3:0]          first_state,
    output logic [47:0]         first_cycles    // cycles of `clk` since configuration
);
    localparam logic [1:0] CLEAR_OK = 2'd0;
    localparam logic [1:0] CLEAR_NOT_ALLOWED = 2'd1;   // nothing latched, or mute not read back
    localparam logic [1:0] CLEAR_NOT_SEEN = 2'd2;      // a fault the request does not cite
    localparam logic [1:0] CLEAR_PRESENT = 2'd3;       // a cause is still present

    logic [N_CAUSES-1:0] meta, seen;
    logic [47:0]         cycles;
    logic [1:0]          ready;    // the synchroniser holds real samples

    function automatic [4:0] lowest(input logic [N_CAUSES-1:0] bits);
        integer i;
        begin
            lowest = 5'd0;
            for (i = N_CAUSES - 1; i >= 0; i = i - 1)
                if (bits[i]) lowest = i[4:0];
        end
    endfunction

    wire [N_CAUSES-1:0] fresh = seen & ~latched;

    logic [1:0] verdict;
    always_comb begin
        if (latched == '0 || !muted) verdict = CLEAR_NOT_ALLOWED;
        else if (|((latched | seen) & ~clear_bits) || clear_event != event_count) verdict = CLEAR_NOT_SEEN;
        else if (|(seen | cause)) verdict = CLEAR_PRESENT;
        else verdict = CLEAR_OK;
    end

    assign safe_ok = cfg_rst_n && ready[1] && !(|cause) && !(|seen) && !(|latched);

    always_ff @(posedge clk or negedge cfg_rst_n) begin
        if (!cfg_rst_n) begin
            meta <= '0;
            seen <= '0;
            ready <= 2'b00;
            cycles <= 48'd0;
            latched <= '0;
            summary <= 1'b0;
            event_count <= 32'd0;
            first_valid <= 1'b0;
            first_cause <= 5'd0;
            first_state <= 4'd0;
            first_cycles <= 48'd0;
            clear_done <= 1'b0;
            clear_result <= CLEAR_OK;
        end else begin
            meta <= cause;
            seen <= meta;
            ready <= {ready[0], 1'b1};
            cycles <= cycles + 48'd1;
            summary <= |latched;
            clear_done <= clear_req;
            if (clear_req) clear_result <= verdict;
            if (clear_req && verdict == CLEAR_OK) begin
                latched <= '0;
                first_valid <= 1'b0;
                first_cause <= 5'd0;
                first_state <= 4'd0;
                first_cycles <= 48'd0;
            end else if (|fresh) begin
                latched <= latched | fresh;
                event_count <= event_count + 32'd1;
                if (!first_valid) begin
                    first_valid <= 1'b1;
                    first_cause <= lowest(fresh);
                    first_state <= state;
                    first_cycles <= cycles;
                end
            end
        end
    end
endmodule
