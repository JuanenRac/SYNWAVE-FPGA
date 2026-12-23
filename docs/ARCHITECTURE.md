# SYNWAVE-FPGA architecture

The FPGA design: the real-time part of the signal path and its hardware guards.

It receives registers from SYNWAVE-CONTROL. There are no pin constraints or bitstreams, and the feasibility of the chosen links has not been shown.

Flow: SYNWAVE-CONTROL (registers) -> SYNWAVE-FPGA (safe-by-default logic) -> Converters (RF output).

## Today

A transmit guard in SystemVerilog that is off after reset, with a testbench that runs in simulation. It also has a first FM chain (pre-emphasis, stereo multiplex with pilot, RDS injection, deviation limit with an optional audio limiter and an FM modulator at complex baseband) and a DAB mode I OFDM modulator, without channel coding, time interleaving or TII. Both are compared with host models and exist in simulation only: not synthesised or timed, not wired to the transmit guard and without pins.

![Architecture](../images/architecture.svg)
