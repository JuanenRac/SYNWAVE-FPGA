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

## Control register bank

RTL: `rtl/synwave_swctrl_regs.sv` (AXI4-Lite). Testbench: `tb/synwave_swctrl_regs_tb.sv`. It is not yet joined with the read-only registers above. It has no transmit control: the RF state reads disarmed, the mute bit reads 1 and no write arms or unmutes.

The map of a unit is not in this repository: offsets, identity, version and bit positions are parameters of the module, given at build time from a private file. The defaults are invented examples.

## Mute check

`rtl/synwave_mute_check.sv`: silence needs the mute order, the permission absent and a valid silent detector. A disagreement longer than `DEADLINE_CYCLES` latches `mismatch`, which clears only with a new rise of the acknowledge while the three agree. Left at zero, a disagreement latches at once.

## Emission gate

`rtl/synwave_rf_gate.sv` joins the sum of carriers, the level ceiling, the transmit guard, the fault latch and the watches. Without permission to emit, or above the ceiling, the samples are zero and `tx_enable` is low. It has no register or message of its own yet, and it is not joined to the control register bank, the frame mailboxes or the DMA reader. Testbenches: `tb/synwave_rf_gate_tb.sv` (two gates side by side, one with factory values) and `tb/synwave_watch_tb.sv`. Simulation only: not synthesised or timed, and nothing has run on hardware.

| Rule | What the gate does |
|---|---|
| Factory values | Emission permit off, no ceiling, nothing loaded, every time and rate limit 0: nothing comes out |
| Permission | Emission permit, interlock, link, live heartbeat, clock at its rate and locked, converter, temperature, no external inhibit, reference where needed, mute read back that agrees, level within the ceiling, no latched fault. Losing any drops the output at once; nothing returns without a fresh arm and then a fresh command |
| Ceiling | Set only disarmed with the mute read back; only a new configuration of the FPGA clears it. A level above it, also with the ramp where it is now, is refused whole. Lowered under the loaded level, nothing arms |
| Heartbeat | Alive after the first value other than zero written after a session opens; only a later value renews it (0 < new - previous < 2^31) |
| Clock of the samples | Counted against an independent clock in windows; a stop with the lock signal still high is seen within two windows |
| Mute read back | Signal heard while muted, or a detector silent while emitting, latches |

A loss while arming is asked for is also latched, in the fault latch. Cause bits (proposed): 1 heartbeat, 2 clock, 3 interlock, 4 converter, 5 link, 6 mute read back, 10 temperature, 11 new session while armed.

`inhibit_reason` (proposed register `INHIBIT_REASON`): 0 not armed, 1 heartbeat, 2 clock, 3 interlock, 4 converter, 5 link, 6 latched fault, 7 no emission permit or external inhibit, 8 reference missing, 9 too hot, 10 mute read back does not agree, 11 no ceiling.

The design that instantiates the gate gives each input already filtered; `ref_missing` is meant to come from the holdover guard. If the independent clock itself stops, nothing inside the FPGA can see it: `clock_beat` is there for a circuit outside. The gate limits the digital signal, not the power on air.

## LAST_REJECT

The control register bank keeps why the last write that changed nothing was refused: 1 unaligned, 2 outside the map, 3 read only. The write is still answered OKAY. Its offset is a parameter.

## Holdover guard

`rtl/synwave_holdover_guard.sv`: a back-up of the software limit with its own count, fed by a one-second tick and the validity of the external reference. It has no register yet; the software passes the stored count in with `load`. Its times are parameters given at build time; left at zero it blocks arming and cuts. It only takes away: it never gives permission.
