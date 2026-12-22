# Changelog

All notable changes to this project are documented here.

## [Unreleased]

### Fixed

- The transmit guard now latches: after a lost interlock, a lost clock lock, a disarm or a reset, `tx_enable` stays off until, with every cause gone, `armed` is seen at 0 and raised again, followed by a new command. It no longer comes back by itself. Losing any of these drops the output without waiting for the clock, so a stopped clock does not hold it on, and the inputs are synchronised. Regression cases in the testbench, in simulation only. A clock that stops while the lock signal stays high is still not detected.

### Changed

- Arming no longer enables transmission: the transmit guard has a new input, `tx_cmd`. Armed means muted; `tx_enable` rises only on a command seen at 0 after arming and then raised. A command already high out of reset or at the moment of arming does nothing, and dropping it mutes at once without disarming. In simulation only.
- The project manifest now declares `evidence: simulator`: the transmit guard is simulated at register-transfer level with Icarus Verilog in CI (reset, every condition, open interlock, disarmed, unblocked clock). The board has not been validated and the project stays hardware bound; maturity stays scaffolding.
- The name and e-mail of the author are now in the file headers and in an author section of the README in the eight languages.
- README (eight languages): SYNWAVE-UPDATER added to the related repositories.
- The workflows use the newer pinned versions of the actions they call.

### Known limitations

- The transmit guard does not detect a clock that stops while `clock_locked` stays high; that needs a second clock or an external hardware inhibit.

## [0.0.1]

- Repository skeleton: Transmit guard in SystemVerilog with a simulation testbench.
