// =============================================================================
// SYNWAVE - rtl/synwave_status_regs.sv
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
// CERN-OHL-S-2.0 - see LICENSE
// =============================================================================
`timescale 1ns / 1ps

// Read-only registers INHIBIT_REASON (0x58), MUTE_FEEDBACK (0x5C), REF_STATUS (0x68), REF_ERROR (0x6C) and LEVEL_CEILING (0x70); see docs/REGISTER_MAP.md. It is a read
// port to put behind the control register bank. `clk` is the fixed register clock; the reference is measured in `meas_clk`,
// derived from the OCXO. If the measurement stops answering (for example because `meas_clk` stopped), REF_STATUS and
// REF_ERROR read 0: a stale value is never shown as good. Nothing here enables or disables anything.
module synwave_status_regs #(
    parameter int MEAS_CLK_HZ = 102_400_000,
    parameter int GATE_PERIODS = 100_000_000,
    parameter int LIMIT_PPM = 100,
    parameter int PPS_CYCLES = MEAS_CLK_HZ,
    parameter int STALE_CYCLES = 1000,      // `clk` cycles without a new snapshot before the measurement reads 0
    parameter int SETTLE_CYCLES = 20_000,   // `clk` cycles of unchanged mute request and read-back before it is valid
    parameter int GATE_SECONDS = GATE_PERIODS / 10_000_000,  // length of a gate, as REF_STATUS gives it
    parameter int AGE_CYCLES = MEAS_CLK_HZ  // `meas_clk` cycles of one second, for the age of the measurement
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        meas_clk,
    input  logic        meas_rst_n,
    input  logic        ref10m_in,
    input  logic        pps_in,
    // Mute request and the read-back of the permission chain, all asynchronous to `clk`.
    input  logic        mute_requested,
    input  logic        mute_fb,            // 1 = the RF detector confirms silence
    input  logic        detector_ready,     // 1 = the module that holds the detector is powered and good
    input  logic        loop_ok,            // BUCLE_OK
    input  logic        cut_latched,        // CORTE_MEM
    input  logic        rf_permit_fb,       // RF_PERMIT_FB
    input  logic [31:0] inhibit_reason,     // from the emission gate, each bit on its own
    input  logic [31:0] level_ceiling,      // the stored ceiling; it changes only while muted and disarmed
    input  logic [11:0] addr,
    output logic [31:0] rdata,              // one `clk` after `addr`
    output logic        hit,                // `addr` is one of the registers of this module
    output logic        ref_valid           // the external reference has a fresh and valid measurement
);
    logic meas_present, meas_valid, meas_pps, meas_updated;
    logic signed [31:0] meas_error;

    synwave_ref_meter #(
        .CLK_HZ(MEAS_CLK_HZ), .GATE_PERIODS(GATE_PERIODS), .LIMIT_PPM(LIMIT_PPM), .PPS_CYCLES(PPS_CYCLES)
    ) meter (
        .clk(meas_clk), .rst_n(meas_rst_n), .ref10m_in(ref10m_in), .pps_in(pps_in),
        .present(meas_present), .valid(meas_valid), .pps_present(meas_pps), .error(meas_error),
        .updated(meas_updated)
    );

    // Seconds since the last result of a gate, up to 65535.
    logic [31:0] age_cycles;
    logic [15:0] age_s;
    always_ff @(posedge meas_clk) begin
        if (!meas_rst_n || !meas_valid || meas_updated) begin
            age_cycles <= 32'd0;
            age_s <= 16'd0;
        end else if (age_cycles + 32'd1 >= AGE_CYCLES) begin
            age_cycles <= 32'd0;
            if (age_s != 16'hFFFF) age_s <= age_s + 16'd1;
        end else begin
            age_cycles <= age_cycles + 32'd1;
        end
    end

    // Request and acknowledge: the snapshot does not change while the other side reads it.
    logic        req, ack;
    logic [50:0] snapshot;                  // {age, pps, valid, present, error}
    logic [1:0]  ack_sync, req_sync;

    always_ff @(posedge meas_clk) begin
        if (!meas_rst_n) begin
            req <= 1'b0;
            snapshot <= 51'd0;
            ack_sync <= 2'b00;
        end else begin
            ack_sync <= {ack_sync[0], ack};
            if (ack_sync[1] == req) begin
                snapshot <= {age_s, meas_pps, meas_valid, meas_present, meas_error};
                req <= ~req;
            end
        end
    end

    logic [50:0] held;
    logic [31:0] age;
    wire         fresh = age < STALE_CYCLES;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            req_sync <= 2'b00;
            ack <= 1'b0;
            held <= 51'd0;
            age <= STALE_CYCLES;
        end else begin
            req_sync <= {req_sync[0], req};
            if (req_sync[1] != ack) begin
                held <= snapshot;
                ack <= req_sync[1];
                age <= 32'd0;
            end else if (fresh) begin
                age <= age + 32'd1;
            end
        end
    end

    // REF_STATUS: bit 0 external 10 MHz present, bit 1 measurement valid, bit 2 external 1PPS present; while valid,
    // bits 15:8 the length of the gate in seconds and bits 31:16 the age of the measurement in seconds.
    localparam logic [7:0] GATE_S = GATE_SECONDS;
    wire [31:0] ref_status = !fresh ? 32'd0 :
                             {held[33] ? held[50:35] : 16'd0, held[33] ? GATE_S : 8'd0, 5'd0, held[34], held[33], held[32]};
    assign ref_valid = fresh && held[33];
    wire [31:0] ref_error = fresh && held[33] ? held[31:0] : 32'd0;

    // {rf_permit_fb, cut_latched, loop_ok, detector_ready, mute_fb, mute_requested}
    (* ASYNC_REG = "TRUE" *) logic [5:0] pins_meta, pins_sync;
    logic [2:0]  last;                      // {detector_ready, mute_fb, mute_requested} one cycle ago
    logic [31:0] settled;
    wire         unchanged = pins_sync[2:0] == last;
    wire         reading_valid = pins_sync[2] && unchanged && settled >= SETTLE_CYCLES;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pins_meta <= 6'd0;
            pins_sync <= 6'd0;
            last <= 3'd0;
            settled <= 32'd0;
        end else begin
            pins_meta <= {rf_permit_fb, cut_latched, loop_ok, detector_ready, mute_fb, mute_requested};
            pins_sync <= pins_meta;
            last <= pins_sync[2:0];
            if (!unchanged || !pins_sync[2]) settled <= 32'd0;
            else if (settled < SETTLE_CYCLES) settled <= settled + 32'd1;
        end
    end

    // MUTE_FEEDBACK: bit 0 mute requested, 1 mute read back, 2 reading valid, 3 loop closed, 4 cut latched, 5 permission.
    wire [31:0] mute_feedback = {26'd0, pins_sync[5], pins_sync[4], pins_sync[3], reading_valid,
                                 reading_valid && pins_sync[1], pins_sync[0]};

    // The bits of INHIBIT_REASON are independent: two flip-flops each.
    logic [31:0] reason_meta, reason_sync;
    // A word, not independent bits: taken once it has been the same in two samples.
    logic [31:0] ceiling_meta, ceiling_sync, ceiling_seen;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ceiling_meta <= 32'd0;
            ceiling_sync <= 32'd0;
            ceiling_seen <= 32'd0;
        end else begin
            ceiling_meta <= level_ceiling;
            ceiling_sync <= ceiling_meta;
            if (ceiling_meta == ceiling_sync) ceiling_seen <= ceiling_sync;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            reason_meta <= 32'd0;
            reason_sync <= 32'd0;
        end else begin
            reason_meta <= inhibit_reason;
            reason_sync <= reason_meta;
        end
    end

    assign hit = addr == 12'h058 || addr == 12'h05C || addr == 12'h068 || addr == 12'h06C || addr == 12'h070;

    always_ff @(posedge clk) begin
        if (!rst_n) rdata <= 32'd0;
        else begin
            case (addr)
                12'h058: rdata <= reason_sync;
                12'h05C: rdata <= mute_feedback;
                12'h068: rdata <= ref_status;
                12'h06C: rdata <= ref_error;
                12'h070: rdata <= ceiling_seen;
                default: rdata <= 32'd0;
            endcase
        end
    end
endmodule
