# SYNWAVE-FPGA signal path, in simulation

A first FM multiplex chain and a DAB OFDM modulator in SystemVerilog, each compared with a model that runs on a computer. **Everything here has only been simulated**: it has not been synthesised or timed for any device, it is not connected to the transmit guard, to pins or to a converter, and nothing has run on hardware.

```bash
python3 tb/run_dsp_sim.py      # needs iverilog and vvp; also run by the "DSP simulation" workflow
python3 tb/model/test_models.py   # the host models alone, no simulator needed (7 tests)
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

`rtl/synwave_dab_ofdm.sv`, after ETSI EN 300 401 V2.1.1, clause 14: null symbol, phase reference symbol, 75 symbols of pi/4 D-QPSK with frequency interleaving, inverse FFT of 2048 points and guard interval of 504 samples. One frame of 196 608 samples per `start`. Its input is the 3072 bits of each data symbol, already coded and time interleaved: channel coding, time interleaving, the FIC and MSC structure and TII are **not** here.

- Scale: 128 output units per carrier of unit amplitude, about -16 dBFS RMS, saturated. No crest factor reduction and no spectrum shaping.
- About 40 000 clocks per symbol and two output buffers: the clock must be at least 16 times the sample rate. The testbench paces it at 24 clocks per sample.
- The testbench compares **every sample of a frame** with a reference computed in floating point from the formulas of the standard: the largest difference allowed is **2 LSB** of the 16-bit output, on I and on Q. The runner also demodulates the simulated frame and requires every bit back.
- A second frame is taken at a fixed pace to check that there is no gap and that nothing comes out while `tx_enable` is 0.

## Tables

The ROM contents in `rtl/*.hex` are written by `python3 tb/model/write_tables.py`; the model tests fail if they differ. The tools read them from the repository root.
