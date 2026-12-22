# SYNWAVE-FPGA register map

Proposed registers, little-endian 32-bit words at byte offsets of the control register bank. They are read only. They are checked in simulation only: the pins, the clocks and the control register bank that would carry them are not part of this repository, and nothing has run on hardware.

RTL: `rtl/synwave_status_regs.sv` (read port) and `rtl/synwave_ref_meter.sv`. Testbench: `tb/synwave_status_regs_tb.sv`.

| Offset | Name | Access | Reset |
|---:|---|---|---|
| 0x5C | MUTE_FEEDBACK | RO | 0 |
| 0x68 | REF_STATUS | RO | 0 |
| 0x6C | REF_ERROR | RO | 0 |

## 0x5C MUTE_FEEDBACK

| Bit | Meaning |
|---:|---|
| 0 | Mute requested |
| 1 | Mute read back from the RF detector (`MUTE_FB`). Reads 0 while bit 2 is 0 |
| 2 | Reading valid: the module with the detector is powered and good, and neither the request nor the read-back has changed for the settle time |
| 3 | Permission loop closed (`BUCLE_OK`) |
| 4 | Cut latched (`CORTE_MEM`) |
| 5 | Permission present (`RF_PERMIT_FB`) |
| 31:6 | Read 0 |

The register only reports. It does not compare the three readings, latch a mismatch or grant permission. The polarity of each input (1 as described above) and the settle time are parameters of the design to be confirmed with the hardware.

## 0x68 REF_STATUS

| Bit | Meaning |
|---:|---|
| 0 | External 10 MHz present |
| 1 | Measurement valid |
| 2 | External 1PPS present |
| 31:3 | Read 0 |

## 0x6C REF_ERROR

Signed 32-bit, units of 0.1 ppb: (external 10 MHz - OCXO) / OCXO. Positive means the external reference is the faster one. It reads 0 unless bit 1 of REF_STATUS is 1; read REF_STATUS first.

## Reference correction

The DAC always runs from the internal OCXO. The external reference never replaces it and no clock is switched: it only disciplines the OCXO, slowly.

| Step | Where | What |
|---|---|---|
| Measure | FPGA | Counts cycles of the clock derived from the OCXO over a fixed number of periods of the external 10 MHz |
| Decide | Software | Rejects jumps and stale values, filters and limits each step |
| Trim | Software and tuning converter | Moves the tuning voltage of the OCXO |

Losing the reference clears REF_STATUS bit 1 and leaves the OCXO where it was. Only the measurement is in this repository.

- The default gate is 100 000 000 periods (10 s). One cycle of 102.4 MHz over 10 s is about 1 ppb; a resolution of 0.1 ppb needs 100 s.
- A missing, extra or late edge discards the gate in progress and the last result.
- A result further than the limit (default 100 ppm) from zero is not reported as valid.
- If the measurement clock stops, REF_STATUS and REF_ERROR read 0.

## Telemetry from the FPGA

| Signal | Source |
|---|---|
| `CLOCK_REF_ERROR` | REF_ERROR, valid with REF_STATUS bit 1; divide by 10 for ppb |
| `RF_MUTE_FB` | MUTE_FEEDBACK bit 1, valid with bit 2 |
| `RF_CHAIN_STATE` | MUTE_FEEDBACK bits 3, 4 and 5 |

The position of the OCXO tuning (`CLOCK_OCXO_TUNE`) is set outside the FPGA and has no register here.

## Control register bank (SWCTRL ABI 0.1, proposed)

RTL: `rtl/synwave_swctrl_regs.sv` (AXI4-Lite). Testbench: `tb/synwave_swctrl_regs_tb.sv`. It is not yet joined with the read-only registers above.

| Offset | Name | Access | Reset |
|---:|---|---|---|
| 0x00 | ID_MAGIC | RO | 0x53594E57 (`SYNW`) |
| 0x04 | ABI_VERSION | RO | 0x00000001 (major 0, minor 1) |
| 0x08 | FPGA_BUILD_ID | RO | set at build |
| 0x0C | CAPABILITIES | RO | 0 |
| 0x10 | STATUS | RO | 0x00000040: bit 0 FPGA ready, 1 host seen, 2 clock lock, 3 DAC ready, 4 fault active, 5 RF armed (always 0), 6 mute asserted (always 1) |
| 0x14 | FAULT_STICKY | RO, write 1 to clear | bit 0: a fault was active. A fault still present wins over the clear |
| 0x18 | HOST_HEARTBEAT | RW | stored only; nothing expires yet |
| 0x1C | HOST_GENERATION | RO | 0 |
| 0x20 | CONTROL | WO | does nothing |
| 0x24 | CONTROL_KEY | WO | does nothing |
| 0x28 | RF_STATE | RO | 0 (disarmed) |
| 0x2C | LAST_REJECT | RO | 0 |

## Mute check

`rtl/synwave_mute_check.sv`: silence needs the mute order, the permission absent and a valid silent detector. A disagreement longer than `DEADLINE_CYCLES` latches `mismatch`, which clears only with a new rise of the acknowledge while the three agree.

## Holdover guard

`rtl/synwave_holdover_guard.sv`: a back-up of the software limit with its own count, fed by a one-second tick and the validity of the external reference. It has no register yet; the software passes the stored count in with `load`. It only takes away: it never gives permission.
