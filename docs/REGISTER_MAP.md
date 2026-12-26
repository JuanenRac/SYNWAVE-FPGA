# SYNWAVE-FPGA register map

Proposed registers, little-endian 32-bit words at byte offsets of the control register bank. They are read only. They are checked in simulation only: the pins, the clocks and the control register bank that would carry them are not part of this repository, and nothing has run on hardware.

RTL: `rtl/synwave_status_regs.sv` (read port) and `rtl/synwave_ref_meter.sv`. Testbench: `tb/synwave_status_regs_tb.sv`.

| Offset | Name | Access | Reset |
|---:|---|---|---|
| 0x58 | INHIBIT_REASON | RO | 0 |
| 0x5C | MUTE_FEEDBACK | RO | 0 |
| 0x68 | REF_STATUS | RO | 0 |
| 0x6C | REF_ERROR | RO | 0 |
| 0x70 | LEVEL_CEILING | RO | 0 |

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
| 7:3 | Read 0 |
| 15:8 | Length of the measurement gate in seconds (10 or 100 in a unit). 0 while bit 1 is 0 |
| 31:16 | Age of the measurement in seconds, up to 65535. 0 while bit 1 is 0 |

## 0x6C REF_ERROR

Signed 32-bit, units of 0.1 ppb: (external 10 MHz - OCXO) / OCXO. Positive means the external reference is the faster one. It reads 0 unless bit 1 of REF_STATUS is 1; read REF_STATUS first.

## 0x70 LEVEL_CEILING

The stored ceiling of the digital level, unsigned Q0.32; 0 while there is none. It cannot be written by register: it is set by a message or by the port of the gate, only disarmed with the mute read back.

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

`rtl/synwave_rf_gate.sv` joins the sum of carriers, the level ceiling, the transmit guard, the fault latch and the watches. Without permission to emit, or above the ceiling, the samples are zero and `tx_enable` is low. `rtl/synwave_top.sv` joins it to the control register bank, the frame mailboxes and the DMA reader (see "Joined design"). Testbenches: `tb/synwave_rf_gate_tb.sv` (two gates side by side, one with factory values) and `tb/synwave_watch_tb.sv`. Simulation only: not synthesised or timed, and nothing has run on hardware.

| Rule | What the gate does |
|---|---|
| Factory values | Emission permit off, no ceiling, nothing loaded, every time and rate limit 0: nothing comes out |
| Permission | Emission permit, interlock, link, live heartbeat, clock at its rate and locked, converter, temperature, no external inhibit, reference where needed, mute read back that agrees, level within the ceiling, no latched fault. Losing any drops the output at once; nothing returns without a fresh arm and then a fresh command |
| Ceiling | Set only disarmed with the mute read back; only a new configuration of the FPGA clears it. A level above it, also with the ramp where it is now, is refused whole. Lowered under the loaded level, nothing arms |
| Heartbeat | Alive after the first value other than zero written after a session opens; only a later value renews it (0 < new - previous < 2^31) |
| Clock of the samples | Counted against an independent clock in windows; a stop with the lock signal still high is seen within two windows |
| Mute read back | Signal heard while muted, or a detector silent while emitting, latches |

Silence is judged on air only while samples are flowing (`feeding`), so a gap in the data is not taken for a blind detector. A loss while arming is asked for is also latched, in the fault latch. Cause bits (proposed): 1 heartbeat, 2 clock, 3 interlock, 4 converter, 5 link, 6 mute read back, 10 temperature, 11 new session while armed.

### Level changes over a time

`rtl/synwave_gain_ramp.sv`, one for the sum and one for each channel, takes a level that a `LEVEL_SET_REQUEST` changes from the value it has to the new one in a straight line over `ramp_ms`. `CLK_PER_MS`, the sample clock cycles of one millisecond, is a parameter. A level moves at most one step of its 17 bits per cycle, so a very short time on a slow clock takes longer. A load of the plain port is applied at once, and so is any load while `tx_enable` is low: losing the permission ends a ramp, and the next arm starts at the new value. While a level is on its way, the ceiling check counts for each level the larger of its present and new values, so an order can be refused until an earlier one has come down; a detector silent on air is not judged.

`inhibit_reason` (proposed register `INHIBIT_REASON`): 0 not armed, 1 heartbeat, 2 clock, 3 interlock, 4 converter, 5 link, 6 latched fault, 7 no emission permit or external inhibit, 8 reference missing, 9 too hot, 10 mute read back does not agree, 11 no ceiling.

The design that instantiates the gate gives each input already filtered; `ref_missing` comes from the holdover guard. If the independent clock itself stops, nothing inside the FPGA can see it: `clock_beat` is there for a circuit outside. The gate limits the digital signal, not the power on air.

## LAST_REJECT

The control register bank keeps why the last write that changed nothing was refused: 1 unaligned, 2 outside the map, 3 read only. The write is still answered OKAY. Its offset is a parameter.

## Holdover guard

`rtl/synwave_holdover_guard.sv`: a back-up of the software limit with its own count, fed by a one-second tick and the validity of the external reference. The software passes the stored count in with `load`. Its times are parameters given at build time. It only takes away: it never gives permission.

| Case | Not strict (default) | Strict |
|---|---|---|
| Never referenced (`never_referenced`) | Arms and emits; the software raises the alarm | A DAB or single frequency profile is not armed |
| Reference lost, time left | Arms and emits | A DAB or single frequency profile is not armed; what is on air stays |
| Time used up | No new arm; cut after the grace time | The same |
| Renewal by a person (`renew`) | Any profile, before or after the time is used up | Only a profile that needs no reference |

`guard_off` switches the back-up off. With the times left at zero it blocks and cuts only once there is a count (in strict mode, from the start).

## Joined design

`rtl/synwave_top.sv`, in simulation only. Three clocks: registers, frames and DMA; samples; watches and faults.

| Path | What it does |
|---|---|
| Inbound mailbox, `synwave_host_rx` | Checks each frame and hands it to the message engine. By itself it opens the session on `HELLO` with a new identifier and drops the arm order on `ENGINE_DISARM`, until the order is seen down. Refused and not handled frames are counted |
| Message engine, `synwave_msg_engine` and `synwave_order_bridge` | Answers the frames and carries the orders to the gate (see "Message engine") |
| Outbound mailbox, `synwave_fault_events` and the message engine | Replies and events share it and one sequence number; events go first. One `FAULT_EVENT` frame for each latched fault: code = cause number, severity CRITICAL, latched and safety, event number, raw code (cause 6: 1 heard while muted, 2 blind detector), monotonic time in microseconds. Sent again after a bus reset while still latched |
| DMA reader, `synwave_dma_playout` | Two blocks of samples (Q upper half, I lower half) into carrier 0. A faulted block is never played; with nothing to play the samples are zero |
| Registers | Heartbeat from the control register bank to the watch; `FAULT_STICKY` summary; 0x58, 0x5C, 0x68, 0x6C and 0x70 on their own read port |

Not in the logic: configuration (`CONFIG_STAGE`, `COMMIT`, `ABORT`) and `REGISTER_READ` are refused with `NOT_READY`; the plain load port stands for the committed configuration. No PCIe endpoint and no pins.

## Message engine

`rtl/synwave_msg_engine.sv` writes one reply for each frame with both CRCs right; `rtl/synwave_order_bridge.sv` carries the ceiling, level and fault clear orders to the clocks of the gate. The switch `engine_enable` is off from the factory: then arming, activating, level changes and fault clearing are answered `NOT_READY` and only the plain ports of the design give those orders. With it on, the plain ports of those orders are not used. Testbenches: `tb/synwave_msg_engine_tb.sv` and the last stage of `tb/synwave_top_tb.sv`.

| Message | What happens | Reply |
|---|---|---|
| `HELLO` | A new identifier other than 0 opens the session; while armed this latches a fault | `HELLO_ACK`: largest payload, watchdog time, latched faults |
| `HEARTBEAT` | Information only; the register renews the watchdog | none |
| `GET_STATUS` | State, RF on, latched faults, `inhibit_reason`, mute, clock, seconds since configuration | `STATUS_REPLY` |
| `ENGINE_ARM_REQUEST` | Arms, muted, for `validity_ms`; refused with its causes (`EXTERNAL_REF_REQUIRED`, `INTERLOCK_ACTIVE`, `FAULT_LATCHED`, `CLOCK_UNLOCKED`, `NOT_READY`, `OUT_OF_RANGE` above the ceiling) | `ENGINE_ARM_REPLY` with the arm identifier |
| `TX_ACTIVATE_REQUEST` | Activates the arm it names, or `BAD_STATE` | `TX_ACTIVATE_REPLY` |
| `ENGINE_DISARM` | Disarms; needs no session, boot, sequence or switch | `ENGINE_DISARM_ACK` |
| `LEVEL_CEILING_SET_REQUEST` | Stores the ceiling, only disarmed with the mute read back; taken with the switch off too | `LEVEL_CEILING_SET_REPLY` with the stored value |
| `LEVEL_SET_REQUEST` | While armed or on air, one gain (channel 255 = the sum), never above what was committed nor above the ceiling. `ramp_ms` (20 to 10000) is the time the level takes to reach the new value, in a straight line, on air; muted it is applied at once (see "Level changes over a time") | `LEVEL_SET_REPLY` |
| `FAULT_CLEAR_REQUEST` | Acknowledges the mute check and clears the latch if the request cites every latched fault and the last event; never arms | `FAULT_CLEAR_REPLY` |

A frame before a session, with another boot identifier, or with a jump of the sequence (until the state is read, for arm and activate) is refused with a `NACK`; an old or repeated sequence is ignored. `ENGINE_DISARM` does not move the sequence, so the next arm after it needs the state read first. The same order again with its transaction gets the same reply and is not carried out twice; another order with it is `TXN_CONFLICT`. A reply that finds the outbound mailbox full waits, and is dropped and counted when the next frame comes.

## Rescue image

`rtl/synwave_rescue_top.sv`: the control register bank, the frame mailboxes with the message engine, the loader of a work image and the RF outputs held inhibited. A session can be opened (`HELLO_ACK`), the state read (`STATUS_REPLY` with state 1, `DISCOVERY`) and a disarm is acknowledged; configuration, arming, activating, level, ceiling and fault clear frames get a `NACK` with `NOT_READY`. `rtl/synwave_bitstream_loader.sv` (proposed block at 0x1740): 0x00 `LOAD_CTRL` (bit 0 start, bit 1 abort), 0x04 `LOAD_STATUS` (bits 7:0: 0 free, 1 receiving, 2 checking, 3 done, 4 error; bits 15:8 cause), 0x08 `LOAD_LENGTH`, 0x0C `LOAD_CRC32C`, 0x10 `LOAD_COUNT`, 0x14 `LOAD_FIFO_FREE`, 0x18 `LOAD_DATA`. Causes: 1 bad length, 2 CRC mismatch, 3 aborted, 4 time limit, 5 word lost, 6 RF not inhibited. The host checks signature, version and compatibility before the first byte. The configuration port is a stand-in, and going back to the rescue image from a hung one is a power cycle ordered outside the FPGA. Testbench: `tb/synwave_rescue_tb.sv`.
