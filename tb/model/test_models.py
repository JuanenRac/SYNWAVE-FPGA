# =============================================================================
# SYNWAVE - tb/model/test_models.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""Checks of the host models themselves, so that the testbenches compare with something that is right."""
from __future__ import annotations

import cmath
import math
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))

import dab_model  # noqa: E402
import dab_mux4_model  # noqa: E402
import dab_uep  # noqa: E402
import fm_model  # noqa: E402
import iq_cal_model  # noqa: E402


class Tables(unittest.TestCase):
    def test_committed_tables_are_the_generated_ones(self) -> None:
        for name, make in {**fm_model.TABLES, **dab_model.TABLES, **dab_uep.TABLES, **dab_mux4_model.TABLES}.items():
            with self.subTest(name):
                self.assertEqual((ROOT / name).read_text(encoding="ascii"), make())


class Fm(unittest.TestCase):
    def test_every_scenario_passes_its_floating_point_checks(self) -> None:
        for name, scene in fm_model.scenarios().items():
            with self.subTest(name):
                mpx, iq, clipped = fm_model.run(scene["audio"], fm_model.bit_pattern(), **scene["settings"])
                muted = scene.get("muted", (0, 0))
                iq = [(0, 0) if muted[0] <= n < muted[1] else value for n, value in enumerate(iq)]
                self.assertEqual(fm_model.check(name, mpx, iq), [])
                self.assertEqual(clipped, name in ("limited", "unlimited"))

    def test_the_checks_see_a_wrong_multiplex(self) -> None:
        scene = fm_model.scenarios()["stereo"]
        mpx, iq, _ = fm_model.run(scene["audio"], fm_model.bit_pattern(), **{**scene["settings"], "pilot": 4000})
        self.assertNotEqual(fm_model.check("stereo", mpx, iq), [])


class Uep(unittest.TestCase):
    def test_every_row_fills_its_capacity_units_and_carries_its_bit_rate(self) -> None:
        for rate, level, size, parts, pis, padding in dab_uep.ROWS:
            with self.subTest(rate=rate, level=level):
                self.assertEqual(32 * sum(parts), 24 * rate)  # data bits of 24 ms
                self.assertEqual(4 * sum(n * (8 + pi) for n, pi in zip(parts, pis, strict=True)) + 12 + padding, 64 * size)
        self.assertEqual(len({(rate, level) for rate, level, *_ in dab_uep.ROWS}), 64)


class Dab(unittest.TestCase):
    def test_frame_lengths(self) -> None:
        self.assertEqual(dab_model.FRAME, 196_608)

    def test_phase_reference_covers_every_carrier_once(self) -> None:
        phases = dab_model.phase_reference()
        self.assertEqual(sorted(phases), [k for k in range(-768, 769) if k])

    def test_interleaver_examples_of_the_standard(self) -> None:
        order = dab_model.interleaver()
        self.assertEqual(order[:5], [-513, -14, 329, 692, -733])
        self.assertEqual(order[-3:], [652, 606, 197])
        self.assertEqual(sorted(order), [k for k in range(-768, 769) if k])

    def test_the_reference_frame_demodulates(self) -> None:
        data = dab_model.stimulus()
        frame = dab_model.reference_frame(data)
        self.assertEqual(len(frame), dab_model.FRAME)
        self.assertEqual(max(map(abs, frame[:dab_model.NULL])), 0)
        got, error = dab_model.demodulate(frame)
        self.assertEqual(got, data)
        self.assertLess(error, 1e-9)


class FourEnsembles(unittest.TestCase):
    def test_the_filter_is_flat_and_stops_the_images(self) -> None:
        for frequency in range(0, 768_001, 12_000):
            self.assertLess(abs(20 * math.log10(dab_mux4_model.response(frequency))), 0.05, frequency)
        for frequency in range(1_280_000, 6_144_001, 8_000):
            self.assertLess(20 * math.log10(dab_mux4_model.response(frequency) + 1e-30), -60, frequency)

    def test_four_ensembles_are_read_out_of_one_stream(self) -> None:
        """Floating point, with the filter of the logic: a phase reference and one data symbol per ensemble."""
        coefficients = dab_mux4_model.coefficients()
        data = [dab_model.stimulus(seed)[:1] for seed in (11, 12, 13, 14)]
        composite = [0j] * (dab_mux4_model.FACTOR * (dab_model.NULL + 2 * dab_model.SYMBOL))
        for symbols, offset in zip(data, dab_mux4_model.OFFSETS, strict=True):
            frame = [0j] * dab_model.NULL
            for z in dab_model.carriers(symbols):
                bins = [0j] * dab_model.USEFUL
                for k, value in z.items():
                    bins[k % dab_model.USEFUL] = value
                useful = dab_model._transform(bins, +1)
                frame += useful[-dab_model.GUARD:] + useful
            turns = [cmath.exp(2j * math.pi * n / 12_288) for n in range(12_288)]
            for n in range(len(composite)):
                m, k = divmod(n, dab_mux4_model.FACTOR)
                value = sum(frame[m - t] * coefficients[t * dab_mux4_model.FACTOR + k]
                            for t in range(min(dab_mux4_model.PHASE_TAPS, m + 1)))
                composite[n] += value / 65536 * turns[offset // 1000 * n % 12_288]
        spectra = [dab_mux4_model.Symbol(composite, dab_mux4_model.symbol_start(0, s)) for s in (0, 1)]
        for symbols, offset in zip(data, dab_mux4_model.OFFSETS, strict=True):
            got, error = dab_model.differential([symbol.ensemble(offset) for symbol in spectra])
            self.assertEqual(got, symbols)
            self.assertLess(error, 0.01)
        leak, ripple = dab_mux4_model.spectrum_figures(composite, dab_mux4_model.symbol_start(0, 1))
        self.assertLess(leak, -55)
        self.assertLess(ripple, 0.1)


class IqCorrection(unittest.TestCase):
    modulator = iq_cal_model.Modulator(gain=1.06, phase=math.radians(4), offset_i=200, offset_q=-150)
    tone = [(round(16000 * math.cos(2 * math.pi * 200 * n / 4096)), round(16000 * math.sin(2 * math.pi * 200 * n / 4096)))
            for n in range(4096)]

    def test_the_set_of_a_known_modulator_removes_its_image_and_carrier(self) -> None:
        image, carrier = iq_cal_model.tone_figures(self.modulator.radiate(self.tone), 200)
        self.assertGreater(image, -30)
        self.assertGreater(carrier, -40)
        correction = iq_cal_model.Correction()
        correction.load(True, self.modulator.correction())
        image, carrier = iq_cal_model.tone_figures(self.modulator.radiate(correction.apply(i, q) for i, q in self.tone), 200)
        self.assertLess(image, -70)
        self.assertLess(carrier, -70)
        self.assertEqual(correction.clipped, 0)

    def test_off_it_changes_nothing_and_a_set_out_of_the_window_is_refused(self) -> None:
        correction = iq_cal_model.Correction()
        self.assertEqual(correction.apply(-32768, 32767), (-32768, 32767))
        correction.load(True, self.modulator.correction())
        kept = correction.set
        correction.load(True, iq_cal_model.Coefficients(dc_i=5000))
        self.assertEqual((correction.refused, correction.set, correction.active), (1, kept, True))
        correction.load(False, iq_cal_model.Coefficients(dc_i=5000))
        self.assertEqual((correction.active, correction.apply(1, 2)), (False, (1, 2)))


if __name__ == "__main__":
    unittest.main()
