# SYNWAVE-FPGA architecture

The FPGA design: the real-time part of the signal path and its hardware guards.

It receives registers from SYNWAVE-CONTROL. There are no pin constraints or bitstreams, and the feasibility of the chosen links has not been shown.

Flow: SYNWAVE-CONTROL (registers) -> SYNWAVE-FPGA (safe-by-default logic) -> Converters (RF output).

## FM/MPX: reference bench only

The FM/MPX chain in this FPGA design is only a reference bench, in simulation. In the equipment FM/MPX runs in software (SYNWAVE-ENCODER and SYNWAVE-MUX); this logic is not part of the signal path of the equipment.

## Frame release for a single frequency network

`rtl/synwave_sfn_release.sv` counts samples, notes the sample of each 1PPS and starts a frame on the sample asked for plus the delay of the site. A frame that is late or too far ahead is counted and not taken. A missing, repeated or displaced 1PPS takes the lock away; it holds over for a set time and then latches `cut`, which only a new order clears once locked again. The delay changes only while cut.

In simulation only (`tb/synwave_sfn_release_tb.sv`, two sites with different delays and a 1PPS with jitter from a fixed seed, every figure invented): it is not synthesised or timed, has no registers or pins and is not wired to the transmit guard. It follows no standard of its own; the time stamp that software turns into the target sample is the one of ETSI TS 102 693. Its resolution is one sample; its accuracy would depend on the 1PPS capture, the oscillator and a calibration that do not exist here.

## Safety latch and host link


Three blocks, in simulation only: not synthesised or timed, without pins, a PCIe endpoint or a memory controller, and not yet joined in one top level.

| Block | What it does |
|---|---|
| `rtl/synwave_safety_latch.sv` | Keeps the fault causes and the first fault in its own clock, reset only by the configuration of the FPGA. Its `safe_ok` output only takes permission away; in the testbench it feeds the interlock input of the transmit guard |
| `rtl/synwave_fault_view.sv` | Read copy of the latched word in the bus clock, rebuilt after a bus reset |
| `rtl/synwave_mailbox.sv` | One-way frame mailbox; two of them make both directions. It does not decode frames |
| `rtl/synwave_dma_reader.sv` | Reads one block of one channel in requests that do not cross 4 KiB, with a time limit and a tag per request |

The control register bank is unchanged: its sticky fault bit is a copy that takes the latched summary as a level, so it comes back after a bus reset, and writing 1 to it does not clear the latch. The clear request of the latch has no register or message yet. What each cause bit means, the offsets, the limits and the times belong to a unit and are parameters; a time limit left at zero faults every read. Testbenches `tb/synwave_safety_latch_tb.sv`, `tb/synwave_mailbox_tb.sv` and `tb/synwave_dma_reader_tb.sv`.

## DAB chain and output blocks

In simulation only, not synthesised or timed and without pins: the DAB chain from the bytes of the sub-channels to I/Q (channel coding, time interleaving, frame assembly, OFDM), the sum of carriers with its ramp and mute, the parallel output of the smaller variant and the JESD204B transport and link layers. The sum and the two outputs are not joined to the chain or to the transmit guard. See [DSP.md](https://github.com/JuanenRac/SYNWAVE-FPGA/blob/main/docs/DSP.md).

## Today

A transmit guard in SystemVerilog that is off after reset, with a testbench that runs in simulation. It also has a first FM chain (pre-emphasis, stereo multiplex with pilot, RDS injection, deviation limit with an optional audio limiter and an FM modulator at complex baseband) and a DAB mode I OFDM modulator. Both are compared with host models and exist in simulation only: not synthesised or timed, not wired to the transmit guard and without pins. It also has a mute check, a read-only register bank, the measurement of an external reference and a holdover guard. The transmit guard latches, and arming alone does not enable the output. All of it in simulation only. A frame release block for single frequency networks is simulated too, not wired to the transmit guard. A safety fault latch that a bus reset does not clear, frame mailboxes for the host link and a DMA reader with a time limit are simulated too, not joined in one top level. A DAB mode I chain from bytes to I/Q is simulated as well: channel coding with equal error protection only, time interleaving and frame assembly, with no TII and no interpolation to a converter rate. So are a sum of carriers with gains, ramp and mute, the parallel output of the smaller variant, the JESD204B transport and link layers (not checked against a converter or a vendor core) and a ceiling of the digital level; these are not wired to the transmit guard.

![Architecture](../images/architecture.svg)
