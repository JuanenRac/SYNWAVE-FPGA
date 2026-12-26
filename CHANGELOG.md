# Changelog

All notable changes to this project are documented here.

## [Unreleased]

## [0.0.7] - I/Q correction, test patterns and the four DAB ensembles in simulation

- Project manifest: maturity `functional`, shown by the README files and the banner. Tried with automated tests and simulation, not on real hardware.

### Added

- Correction of an analog I/Q modulator in simulation (`rtl/synwave_iq_correct.sv`): gains, a cross term and two offsets, taken together, refused when out of their window, off after reset. Compared clock by clock with its integer model.
- Self-test pattern in simulation: PRBS7 and PRBS15 generator (`rtl/synwave_prbs_gen.sv`) and a checker that locks by itself and counts each wrong bit once (`rtl/synwave_prbs_check.sv`). It can reach the bus only while the output is silent.
- The four DAB ensembles joined up to the words of the parallel bus (`rtl/synwave_dab_out.sv`), in simulation. The run from ETI(NI) goes through it: with an invented imperfection of the modulator, the correction brings the four ensembles back to the bytes sent; one bad ETI(NI) frame in one ensemble leaves the other three unchanged.

Not synthesised and not tried on a board. The stream is at 12.288 MS/s; the interpolation to the rate of a converter is not made.

- README files (eight languages): four DAB ensembles in one I/Q stream (simulation) and the number of tests.

## [0.0.6] - Level ramp and rescue image with frames

### Added

- Four DAB mode I ensembles in one I/Q stream, in simulation: `rtl/synwave_dab_mux4.sv` takes four ETI(NI) streams through four chains, `rtl/synwave_dab_combine.sv` interpolates each by 6 to 12.288 MS/s, moves it to its frequency with its own oscillator and adds them with the gains, ramp and mute of the sum of carriers. A channel can be switched off; nothing comes out out of reset. Not synthesised or timed, without pins, not joined to the transmit guard or to a converter output.
- Check of that stream against the ETI sent (`tb/run_dab_mux4_sim.py`): the composite is byte for byte the integer model, each chain is within 1 % RMS of the modulator of SYNWAVE-MUX, the four ensembles read out of the composite give the FIC and sub-channel bytes sent, and the power outside the four blocks stays under -50 dB. A testbench of the combiner with fixed seed covers late and switched-off channels, the mute, the ramp and saturation.
- A level order now takes the time it asks for: the sum or one channel moves in a straight line over `ramp_ms` (`rtl/synwave_gain_ramp.sv`), on air only, in simulation. While it moves, the ceiling check counts the larger of the present and new values, and a silent detector is not judged.
- Rescue image in simulation: it now takes frames. A session can be opened, the state is told as `DISCOVERY` and a disarm is acknowledged; every configuration, arming and level frame is answered `NOT_READY`.

## [0.0.5] - Message engine and level ceiling in simulation

### Added

- Message engine of the host link (`rtl/synwave_msg_engine.sv`): `HELLO_ACK`, `STATUS_REPLY` and `NACK` replies, with the rules of session, boot, sequence and repeated transaction. A reply that is not read is dropped when the next frame comes.
- Arm, activate and disarm by frames through the transmit guard, with the causes of a refusal and the validity of an arm. Behind `engine_enable`, off from the factory.
- Level ceiling and level on air by frames: a level is never above what the committed configuration loaded nor above the ceiling.
- Clearing a latched fault by a frame that cites every latched fault and the last event; it never arms.
- `LEVEL_CEILING` (0x70) as a read-only register.
- Joined design in simulation (`rtl/synwave_top.sv`): control register bank, read-only registers, frame mailboxes, DMA reader with two blocks of samples, holdover back-up and emission gate. A `HELLO` frame opens the session and an `ENGINE_DISARM` frame disarms.
- `FAULT_EVENT` frames for every latched fault, with a blind detector told apart from a signal heard while muted.
- `INHIBIT_REASON` as a read-only register; `REF_STATUS` also gives the gate time and the age of the measurement.
- Rescue image in simulation (`rtl/synwave_rescue_top.sv`) with the loader of a work image: length, CRC-32C, abort and time limit; the RF outputs stay inhibited.

### Changed

- Holdover guard: a unit that never had a reference may be armed (`never_referenced` for the alarm), and a renewal is accepted for any profile, before or after the time is used up. The hard rule for DAB and single frequency networks is a `strict` input, off by default, and the back-up can be switched off.
- A silent detector is judged on air only while samples are flowing.

## [0.0.4] - Emission gate, heartbeat and clock watch in simulation

### Documentation

- README (eight languages): the emission gate in simulation, not connected to the outputs yet; test count.

### Added

- Emission gate in simulation (`rtl/synwave_rf_gate.sv`): the level ceiling, the transmit guard, the fault latch and the sum of carriers are joined. Without permission to emit, or above the ceiling, the samples are zero; a level above the ceiling is refused whole, also while the ramp would take it over; factory values let nothing out.
- Watch of the host heartbeat (`rtl/synwave_heartbeat_watch.sv`): only a value later than the one before renews it.
- Watch of the clock of the samples against an independent clock (`rtl/synwave_clock_watch.sv`): a stopped, slow or fast clock drops the output although its lock signal stays high.
- A detector that reads silent while the signal is being emitted is latched as blind (`rtl/synwave_mute_check.sv`).
- `LAST_REJECT` in the control register bank: why the last refused write changed nothing.
- Testbenches for the gate (start up, factory values, edges of the ceiling, loss of heartbeat, clock and link, resets) and for the two watches.

### Changed

- The simulation workflows start on a push to `main` only, so a pull request is checked once.

## [0.0.3] - Unequal error protection, ETI input and frame checker in simulation

- README (eight languages) and architecture page: what the repository does today and the current number of automated tests.
- CI: a push starts the workflow only on `main`, so a pull request is checked once.
- Unequal error protection of DAB audio in the DAB chain (simulation): the 64 profiles (`rtl/synwave_dab_uep.sv`), four puncturing parts and padding bits in the coder, the short form of the protection in the ETI input. Compared with the integer model and, bit for bit, with the coder of SYNWAVE-MUX; the end-to-end check carries one such sub-channel. The level of a sub-channel command is now three bits wide.
- ETI(NI) input of the DAB chain in simulation: `rtl/synwave_dab_eti.sv` finds the frames, checks their two CRCs, lengths, mode and FIC, places them by their frame phase and drives the encoder; a wrong or missing frame becomes an empty CIF. `rtl/synwave_dab_eti_tx.sv` joins it to the chain, from the bytes of ETI to I/Q. Compared with the integer model sample by sample, also with wrong, missing and rejected parts. Not synthesised or timed, without pins and not wired to the transmit guard.
- End-to-end check of the DAB chain in simulation: an ETI(NI) stream of SYNWAVE-MUX goes through the logic, a receiver for the testbench (`tb/model/dab_receive.py`, no synchronisation or noise) reads the I/Q back into ETI(NI), the FIC and the sub-channel bytes have to be the ones sent, SYNWAVE-TOOLS reads the result and the I/Q is compared with the modulator of SYNWAVE-MUX.
- Frame checker in simulation (`rtl/synwave_frame_check.sv`) with the definitions SYNWAVE-CORE generates (`rtl/synwave_frame_pkg.sv`, copied by `tools/sync_frame.py`): size, magic, both CRC-32C, version, type, flags and length, on the same 29 cases as the C++ and Python codecs (`tb/run_frame_sim.py`). Not joined to a mailbox; not synthesised or timed.

### Changed

- README (eight languages): the quick facts give the number of automated tests.

## [0.0.2] - DAB chain and output blocks in simulation

- The build and test launchers run the same benches as the CI (mute check, SWCTRL registers and holdover guard added).
### Changed

- README (eight languages) and architecture page: the DAB chain up to I/Q, the carrier sum, the converter outputs and the level ceiling under what is here today.
- README (eight languages) and architecture page: the safety fault latch, the frame mailboxes and the DMA reader under what is here today.
- The project manifest and the texts of the README files (eight languages) describe what the repository does today in place of calling it a skeleton.
- README (eight languages) brought up to date from the shared sources: what is here today and the features row of the status table now say what is in the repository.
- `docs/DSP.md` says that the FM/MPX chain is only a reference bench, in simulation: in the equipment FM/MPX runs in software.
- README (eight languages) and architecture page: the same note.

### Added

- DAB mode I chain in simulation: puncturing profiles (`rtl/synwave_dab_profile.sv`), energy dispersal and punctured convolutional code (`rtl/synwave_dab_coder.sv`), time interleaver (`rtl/synwave_dab_interleaver.sv`), assembly of the transmission frame (`rtl/synwave_dab_encoder.sv`) and the chain up to I/Q (`rtl/synwave_dab_tx.sv`). Equal error protection only; no TII and no interpolation to a converter rate.
- Integer C++ model of the chain, compared with the logic bit for bit over five transmission frames, and with the reference model of SYNWAVE-MUX.
- Sum of carriers with gains, ramp and mute (`rtl/synwave_carrier_sum.sv`), the parallel output of the smaller variant (`rtl/synwave_eco_out.sv`) and the JESD204B transport and link layers (`rtl/synwave_jesd_tx.sv`), in simulation only; not checked against a converter or a vendor core, and not wired to the transmit guard.
- The "DAB chain simulation" workflow runs them; every testbench ends with a failure if it does not finish.
- Ceiling of the digital level (`rtl/synwave_level_ceiling.sv`): it is set only while disarmed with the mute read back, only the power-on reset clears it, without one nothing may be armed and a configuration that goes past it is flagged. It protects against a fault of the program, not against a host that has been taken over. Simulation only; not wired to the transmit guard.
- Latched safety faults in their own clock (`rtl/synwave_safety_latch.sv`): a bus reset does not reach them, so the causes, the first fault and its time survive it; a pulse of one period is latched, a cause takes the permission away without waiting for the clock, and only a request that cites every latched fault clears them, never while a cause is present. `rtl/synwave_fault_view.sv` copies the word to the bus clock and rebuilds it after a bus reset. Simulated together with the control register bank and the transmit guard.
- Frame mailbox of the control register bank (`rtl/synwave_mailbox.sv`): buffer, length, doorbell and counters; a full box cannot be overwritten and a length out of range is refused. It does not decode frames.
- DMA reader of one channel with a time limit (`rtl/synwave_dma_reader.sv`): late, missing, short, long or failed answers and badly formed commands put the channel in fault, and a late answer is dropped by its tag. Testbench against a memory model with random delays.
- The "Safety and host link simulation" workflow runs the three testbenches. All of it in simulation only: not synthesised or timed, without pins or a PCIe endpoint.
- Frame release for a single frequency network (`rtl/synwave_sfn_release.sv`): a sample counter, 1PPS capture and checking, the delay of the site, late and early frames, holdover and a latched cut that only a new order clears. Its testbench runs in the "DSP simulation" workflow. In simulation only; not wired to the transmit guard.

## [0.0.1] - First release

### Fixed

- The transmit guard now latches: after a lost interlock, a lost clock lock, a disarm or a reset, `tx_enable` stays off until, with every cause gone, `armed` is seen at 0 and raised again, followed by a new command. It no longer comes back by itself. Losing any of these drops the output without waiting for the clock, so a stopped clock does not hold it on, and the inputs are synchronised. Regression cases in the testbench, in simulation only. A clock that stops while the lock signal stays high is still not detected.

### Added

- Repository skeleton: Transmit guard in SystemVerilog with a simulation testbench.
- FM multiplex chain (`rtl/synwave_fm_chain.sv` and its blocks): pre-emphasis, stereo multiplex with pilot, RDS injection, deviation limit and an FM modulator at complex baseband, muted unless `tx_enable` is set. Its testbench compares it bit for bit with a host model and the output is measured against floating-point figures. In simulation only; see `docs/DSP.md`.
- DAB transmission mode I OFDM modulator (`rtl/synwave_dab_ofdm.sv`): null and phase reference symbols, frequency interleaving, differential modulation, inverse FFT and guard interval. A whole frame is compared sample by sample with a floating-point host model (at most 2 LSB) and demodulated back to its bits. No channel coding, time interleaving or TII. In simulation only.
- Simulation bench `tb/run_dsp_sim.py` with its host models and 7 model tests, run by the new "DSP simulation" workflow.
- Holdover guard (`rtl/synwave_holdover_guard.sv`): blocks arming a DAB or single-frequency profile without the external reference and keeps its own count of the time without it, cutting a grace time after the limit. Its times are given at build time; without them it blocks and cuts. A stored count loaded after a restart only raises it. Testbench, in simulation only; not wired to the transmit guard.
- Mute check (`rtl/synwave_mute_check.sv`): compares the mute order with the permission chain and the RF detector and latches a mismatch after a deadline; it clears only with a new acknowledge once they agree. It only observes and is not wired to the transmit guard. Testbench, in simulation only.
- Control register bank behind AXI4-Lite, with its map as build parameters (`rtl/synwave_swctrl_regs.sv`): identity, status, sticky fault and host heartbeat; RF always disarmed and muted, control writes do nothing. Testbench, in simulation only; not a PCIe endpoint.
- Read-only registers MUTE_FEEDBACK (0x5C: mute requested and read back, validity, permission loop, latched cut, permission present), REF_STATUS (0x68) and REF_ERROR (0x6C), described in `docs/REGISTER_MAP.md`. In simulation only, not connected to a control register bank or to pins.
- Measurement of an external 10 MHz against the OCXO clock and presence of an external 1PPS. The external reference only serves to discipline the OCXO: the design switches no clock, and a lost, stopped or out-of-range reference is never shown as valid.

### Changed

- README (eight languages): describe the FM multiplex chain and the DAB OFDM modulator, both in simulation only.
- Arming no longer enables transmission: the transmit guard has a new input, `tx_cmd`. Armed means muted; `tx_enable` rises only on a command seen at 0 after arming and then raised. A command already high out of reset or at the moment of arming does nothing, and dropping it mutes at once without disarming. In simulation only.
- The project manifest now declares `evidence: simulator`: the transmit guard is simulated at register-transfer level with Icarus Verilog in CI (reset, every condition, open interlock, disarmed, unblocked clock). The board has not been validated and the project stays hardware bound; maturity stays scaffolding.
- The name and e-mail of the author are now in the file headers and in an author section of the README in the eight languages.
- README (eight languages): SYNWAVE-UPDATER added to the related repositories.
- The workflows use the newer pinned versions of the actions they call.

### Known limitations

- The transmit guard does not detect a clock that stops while `clock_locked` stays high; that needs a second clock or an external hardware inhibit.
