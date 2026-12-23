# SYNWAVE-FPGA architecture

The FPGA design: the real-time part of the signal path and its hardware guards.

It receives registers from SYNWAVE-CONTROL. There are no pin constraints or bitstreams, and the feasibility of the chosen links has not been shown.

Flow: SYNWAVE-CONTROL (registers) -> SYNWAVE-FPGA (safe-by-default logic) -> Converters (RF output).

## FM/MPX: reference bench only

The FM/MPX chain in this FPGA design is only a reference bench, in simulation. In the equipment FM/MPX runs in software (SYNWAVE-ENCODER and SYNWAVE-MUX); this logic is not part of the signal path of the equipment.

## Frame release for a single frequency network

`rtl/synwave_sfn_release.sv` counts samples, notes the sample of each 1PPS and starts a frame on the sample asked for plus the delay of the site. A frame that is late or too far ahead is counted and not taken. A missing, repeated or displaced 1PPS takes the lock away; it holds over for a set time and then latches `cut`, which only a new order clears once locked again. The delay changes only while cut.

In simulation only (`tb/synwave_sfn_release_tb.sv`, two sites with different delays and a 1PPS with jitter from a fixed seed, every figure invented): it is not synthesised or timed, has no registers or pins and is not wired to the transmit guard. It follows no standard of its own; the time stamp that software turns into the target sample is the one of ETSI TS 102 693. Its resolution is one sample; its accuracy would depend on the 1PPS capture, the oscillator and a calibration that do not exist here.

## Today

A transmit guard in SystemVerilog that is off after reset, with a testbench that runs in simulation. It also has a first FM chain (pre-emphasis, stereo multiplex with pilot, RDS injection, deviation limit with an optional audio limiter and an FM modulator at complex baseband) and a DAB mode I OFDM modulator, without channel coding, time interleaving or TII. Both are compared with host models and exist in simulation only: not synthesised or timed, not wired to the transmit guard and without pins. It also has a mute check, a read-only register bank, the measurement of an external reference and a holdover guard. The transmit guard latches, and arming alone does not enable the output. All of it in simulation only. A frame release block for single frequency networks is simulated too, not wired to the transmit guard.

![Architecture](../images/architecture.svg)
