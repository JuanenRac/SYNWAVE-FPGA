# SYNWAVE-FPGA signal path, in simulation

A first FM multiplex chain, a DAB mode I chain and the output blocks in SystemVerilog, each compared with a model that runs on a computer. **Everything here has only been simulated**: it has not been synthesised or timed for any device, it is not connected to the transmit guard, to pins or to a converter, and nothing has run on hardware.

```bash
python3 tb/run_dsp_sim.py      # needs iverilog and vvp; also run by the "DSP simulation" workflow
python3 tb/model/test_models.py   # the host models alone, no simulator needed (10 tests)
python3 tb/run_dab_sim.py      # DAB chain and output blocks; needs g++ too; the "DAB chain simulation" workflow
python3 tb/run_dab_mux4_sim.py --mux MUX --tools TOOLS   # four ensembles in one I/Q stream; same workflow, its own job
```

The sample rates and levels of the testbenches are example values for the simulation. They are inputs of the blocks, not settings of any equipment.

## FM multiplex chain

**This chain is only a reference bench.** In the equipment the FM processing and the multiplex (MPX) run in software (SYNWAVE-ENCODER and SYNWAVE-MUX); this logic is not part of the signal path of the equipment.

`rtl/synwave_fm_chain.sv`, one sample rate from end to end (456 kHz in the testbench), samples of 16 bits where 32767 is the maximum deviation.

| Block | File | What it does |
|---|---|---|
| Pre-emphasis | `rtl/synwave_preemph.sv` | First order, the time constant given by a coefficient; 0 is flat |
| Level and limiter | `rtl/synwave_mpx_gen.sv` | Scales L and R; `limit_en` clips each, which bounds the sum of M and S |
| Stereo multiplex | `rtl/synwave_mpx_gen.sv` | ITU-R BS.450: M, S on a subcarrier at twice the pilot, pilot |
| RDS | `rtl/synwave_rds_mod.sv` | Differential and biphase coding, shaping filter, subcarrier at three times the pilot; the bits (groups, checkwords) come from outside |
| Deviation limit | `rtl/synwave_mpx_gen.sv` | The multiplex is always clamped to full scale |
| FM modulator | `rtl/synwave_fm_mod.sv` | Complex baseband; I and Q are zero unless `tx_enable` is 1 |

Missing: resampler, audio low-pass at 15 kHz, look-ahead or filtered limiting (the clip here is plain, and its distortion is not filtered out), limiting of the multiplex power, and interpolation up to a converter rate.

### What the bench checks

The testbench compares the multiplex and the I/Q with a fixed-point twin of the logic, bit for bit, at one and at three clocks per sample. The runner then measures the simulated output against floating-point figures: pilot level and phase, the level and sign of M and of both S sidebands, suppressed carriers, the RDS bits recovered by a coherent receiver with no errors, the whole multiplex within 40 LSB (0.12 %) of the floating-point one, pre-emphasis within 0.2 dB up to 15 kHz for 50 and 75 microseconds, no sample beyond full scale with a full-scale input, with and without the limiter, the phase step of the I/Q within 4 mrad of what the multiplex asks, and silence while `tx_enable` is 0.

## DAB mode I OFDM modulator

`rtl/synwave_dab_ofdm.sv`, after ETSI EN 300 401 V2.1.1, clause 14: null symbol, phase reference symbol, 75 symbols of pi/4 D-QPSK with frequency interleaving, inverse FFT of 2048 points and guard interval of 504 samples. One frame of 196 608 samples per `start`. Its input is the 3072 bits of each data symbol, already coded and time interleaved; the blocks of the next section make them. TII is **not** here.

- Scale: 128 output units per carrier of unit amplitude, about -16 dBFS RMS, saturated. No crest factor reduction and no spectrum shaping.
- About 40 000 clocks per symbol and two output buffers: the clock must be at least 16 times the sample rate. The testbench paces it at 24 clocks per sample.
- The testbench compares **every sample of a frame** with a reference computed in floating point from the formulas of the standard: the largest difference allowed is **2 LSB** of the 16-bit output, on I and on Q. The runner also demodulates the simulated frame and requires every bit back.
- A second frame is taken at a fixed pace to check that there is no gap and that nothing comes out while `tx_enable` is 0.

## DAB chain: from ETI to I/Q

`rtl/synwave_dab_eti_tx.sv` is the whole chain of one ensemble: the bytes of ETI(NI) frames (ETSI ETS 300 799, mode I) in, I/Q out. In simulation only.

`rtl/synwave_dab_eti.sv` finds each frame by its synchronisation word and uses it only when both CRCs, the lengths, the mode and the FIC are right; a wrong header is left at once. The frame phase places the four CIFs of a transmission frame. Once a first frame has been used, a wrong or missing frame becomes an empty CIF (zero FIC, no sub-channels), which keeps the time of the multiplex; before that, frames that do not start a transmission frame are dropped. It has one buffer of 6144 bytes and counts what it used, refused, dropped and padded. TIST, ERR and MNSC are not used.

| Block | File | What it does |
|---|---|---|
| Profile | `rtl/synwave_dab_profile.sv` | Puncturing profile of the FIC, of equal error protection, sets A and B, and of unequal protection (`rtl/synwave_dab_uep.sv`) |
| Coder | `rtl/synwave_dab_coder.sv` | Energy dispersal, convolutional code and puncturing, one bit per clock |
| Time interleaver | `rtl/synwave_dab_interleaver.sv` | By position in the CIF, over 16 CIFs |
| Encoder | `rtl/synwave_dab_encoder.sv` | Four CIFs to the 75 data symbols: FIC, sub-channels, padding; refuses what cannot be done |
| Chain | `rtl/synwave_dab_tx.sv` | Encoder and OFDM modulator |
| ETI input | `rtl/synwave_dab_eti.sv` | Demultiplexer of ETI(NI), in front of the chain |

The reference is an integer model in C++ (`tb/model/dab_chain_model.hpp`), stage by stage. The testbenches ask for **the same bits**, without tolerance:

- the profile for every kind, level and bit rate, and 34 codewords up to a whole CIF;
- five transmission frames of a made-up ensemble of six sub-channels, so that the time interleaving is full: every bit pair given to the modulator and every I/Q sample. Ten commands that must be refused are mixed in.

The workflow also compares the C++ model with the floating-point reference model of SYNWAVE-MUX at a fixed commit, written apart: every equal protection profile, the 64 of unequal protection and the FIC bit for bit, and the samples of the five frames within 2 LSB.

### From ETI and back

The testbench `tb/synwave_dab_eti_tx_tb.sv` compares every I/Q sample with the integer model, for a clean stream and for one with leading rubbish, a wrong header CRC, a wrong data CRC, a missing frame and a sub-channel that is refused.

With `--mux` and `--tools` the runner also takes an ETI(NI) stream of SYNWAVE-MUX (random bytes as sub-channel data) through the logic. `tb/model/dab_receive.py`, a receiver written for this bench, demodulates the capture, decodes it with the sub-channels the FIC describes and writes ETI(NI) again: the FIC of 20 CIFs and the sub-channels of the 5 CIFs that can be de-interleaved in full have to be the bytes sent, and SYNWAVE-TOOLS has to read the stream without errors. The I/Q is also compared with the floating-point modulator of SYNWAVE-MUX. The receiver has no synchronisation and sees no noise or channel, so this shows nothing about radio reception.

Missing in this chain: TII, the time stamp of the input frames, the history of a sub-channel that moves in a reconfiguration, double buffering (the encoder does not receive while it sends), interpolation up to the converter rate and the shift of the group of ensembles to its place in the band (see the next section for up to 12.288 MS/s). The frame and interleaver memories are written as plain arrays; a device would need block and external memory.

## Four ensembles in one I/Q stream

`rtl/synwave_dab_mux4.sv` is four of the chains above (from ETI) and `rtl/synwave_dab_combine.sv`, which puts their I/Q side by side in one stream. In simulation only.

| Step | What it does |
|---|---|
| Interpolation | Each ensemble from 2.048 to 12.288 MS/s: polyphase FIR of 96 taps (`rtl/synwave_dab_interp6.hex`), flat within 0.05 dB up to 768 kHz and over 60 dB down from 1 280 kHz |
| Frequency | One oscillator per ensemble: 48 bits of phase, 12 bits of them into the sine table. The offset is a signed word, the fraction of 12.288 MHz times 2^48, computed by the host |
| Sum | `rtl/synwave_carrier_sum.sv`: gain per ensemble, gain of the sum, ramp, saturation counted, mute |

- One output sample is made when `sample_en` is 1 and every enabled channel has its sample; a late channel stops them all, so they stay aligned sample for sample.
- `channel_enable` switches each ensemble off: it is not waited for, its input is thrown away and it adds nothing.
- Out of reset, with every control at zero, the output is zero; it sounds only with `safe_ok`, a rise of `run`, an enabled channel and a gain.
- The saturations of the filters and mixers (`limit_count`) and of the sum (`clip_count`) are counted.

The testbench of the chain of four uses four adjacent blocks, 1.712 MHz apart, as offsets of -2 568, -856, +856 and +2 568 kHz around their middle. `tb/run_dab_mux4_sim.py` has SYNWAVE-MUX write four different ensembles (random bytes from fixed seeds) and checks the result against them:

1. the composite is, byte for byte, the integer model (`tb/model/dab_combine_model.hpp`) applied to the I/Q of the four chains;
2. the I/Q of each chain is within 1 % RMS of the floating-point modulator of SYNWAVE-MUX;
3. the carriers of each ensemble, read out of the composite and decoded, give the FIC of 20 CIFs and the sub-channels of 5 CIFs as sent, and SYNWAVE-TOOLS reads the result without errors;
4. in three symbols, the power outside the four blocks is under -50 dB of the power inside and every carrier is within 0.25 dB of the mean.

`tb/synwave_dab_combine_tb.sv` compares the combiner alone with the model on random samples from a fixed seed, with late and switched-off channels, the mute, the ramp and saturation.

Missing: the ensembles share no time stamp (they leave together because they start together), a missing stream stops the four instead of ramping its ensemble down, one inverse FFT per chain instead of a shared one, no interpolation from 12.288 MS/s to a converter rate and no oscillator there, no correction of the sine table (its spurs are those of 12 bits of phase), no crest factor reduction. The arithmetic of an output sample is done in one clock: a device would need it pipelined, and no resource or timing figure exists. It is not wired to the transmit guard or the emission gate. The receiver of the check has no synchronisation and sees no noise or channel.

## From four ensembles to the words of the bus

`rtl/synwave_dab_out.sv` is `rtl/synwave_dab_mux4.sv`, the correction of the analog modulator, the parallel output and the self-test pattern in one. In simulation only; nothing has been synthesised or tried on a board.

### Correction of the analog modulator

For the variant with an analog I/Q modulator. `rtl/synwave_iq_correct.sv` computes `i' = gain_i * i + dc_i` and `q' = gain_q * q + cross * i + dc_q` (gains in Q2.16, offsets in output units): this undoes a gain and phase imbalance up to a constant rotation, and cancels the leak of the carrier. The five numbers are taken together; a set out of the window (gains 0.5 to 1.5, cross to 0.5, offsets to 4096) is refused and counted, and the set in use is kept. It is off after reset. It does not measure anything: where the numbers come from is for the software, and there is none yet. It does not correct an imbalance that changes with frequency, or a delay between I and Q.

`tb/synwave_iq_correct_tb.sv` compares it clock by clock with the integer model (`tb/model/iq_cal_model.py`) on 4000 random cases. In the model tests, a tone through an invented modulator (0.5 dB, 4 degrees, offsets) has its image and carrier under -70 dB after the correction. In the run of four ensembles the invented imperfection is 0.8 dB and 6 degrees plus offsets: without the correction the image of each ensemble falls on the one at the opposite offset; with it, what the modulator model radiates is decoded back to the ETI(NI) sent and the power outside the blocks stays under -50 dB.

### Self-test pattern

`rtl/synwave_prbs_gen.sv` makes PRBS7 (x^7 + x^6 + 1) or PRBS15 (x^15 + x^14 + 1), 32 bits per step; `rtl/synwave_prbs_check.sv` locks to it by itself, counts wrong bits once each, loses the lock on a broken line and never locks on a stuck one. In `rtl/synwave_dab_out.sv` the pattern reaches the bus only while the output is silent (`mute`, or no permission), and leaves in the same clock in which the mute does; the testbench asks for it during the whole transmission and requires that it never shows. The checker is there for a loop back: no converter reads this pattern (the fixed pairs of `test_en` are the ones for the sample error detector of a converter), and the JESD204B output has no pattern of its own.

### A fault in one ensemble

The run of four repeats one transmission frame with one bad ETI(NI) frame in one ensemble: it is counted, and the I/Q of the other three is the same byte for byte. A stream that stops altogether still stops the four.

## Output blocks

Not joined to each other, and only the parallel output to the chain above. What a converter or a vendor core would do with their words is not shown by these testbenches.

| Block | File | What it does |
|---|---|---|
| Sum | `rtl/synwave_carrier_sum.sv` | Gain per carrier, sum gain with a ramp, saturation counted, mute without a ramp when the permission goes; equal to its C++ model over 6000 samples |
| Parallel output | `rtl/synwave_eco_out.sv` | Smaller variant: I and Q words for a double data rate bus with its frame signal; a test pattern only while muted |
| JESD204B transmit | `rtl/synwave_jesd_tx.sv` | Three lanes, two converters, four octets per frame, 32 frames per multiframe, Subclass 1: code group synchronisation, lane alignment, scrambling, alignment characters, SYNC~ and SYSREF |

The JESD204B testbench is a receiver written for it: it checks the alignment sequence and 8000 data words against the C++ model, reads the samples back through a descrambler and tries SYNC~ and SYSREF faults. There is no 8b/10b coding, no transceiver and no converter; it has not been checked against a vendor core or the standard's compliance tests.

## Tables

The ROM contents in `rtl/*.hex` are written by `python3 tb/model/write_tables.py`; the model tests fail if they differ. The tools read them from the repository root.
