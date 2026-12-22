# Changelog

All notable changes to this project are documented here.

## [Unreleased]

### Added

- Read-only registers MUTE_FEEDBACK (0x5C: mute requested and read back, validity, permission loop, latched cut, permission present), REF_STATUS (0x68) and REF_ERROR (0x6C), described in `docs/REGISTER_MAP.md`. In simulation only, not connected to a control register bank or to pins.
- Measurement of an external 10 MHz against the OCXO clock and presence of an external 1PPS. The external reference only serves to discipline the OCXO: the design switches no clock, and a lost, stopped or out-of-range reference is never shown as valid.

### Changed

- The project manifest now declares `evidence: simulator`: the transmit guard is simulated at register-transfer level with Icarus Verilog in CI (reset, every condition, open interlock, disarmed, unblocked clock). The board has not been validated and the project stays hardware bound; maturity stays scaffolding.
- The name and e-mail of the author are now in the file headers and in an author section of the README in the eight languages.
- README (eight languages): SYNWAVE-UPDATER added to the related repositories.
- The workflows use the newer pinned versions of the actions they call.

### Known limitations

- The transmit guard (`rtl/synwave_tx_guard.sv`) does not latch: an open interlock drops `tx_enable` at once, but while `armed` stays high the output comes back on its own when the interlock closes again (and, in the same way, when a lost clock lock returns).

## [0.0.1]

- Repository skeleton: Transmit guard in SystemVerilog with a simulation testbench.
