# SYNWAVE-FPGA architecture

The FPGA design: the real-time part of the signal path and its hardware guards.

It receives registers from SYNWAVE-CONTROL. There are no pin constraints or bitstreams, and the feasibility of the chosen links has not been shown.

Flow: SYNWAVE-CONTROL (registers) -> SYNWAVE-FPGA (safe-by-default logic) -> Converters (RF output).

## Today

A transmit guard in SystemVerilog that is off after reset, with a testbench that runs in simulation.

![Architecture](../images/architecture.svg)
