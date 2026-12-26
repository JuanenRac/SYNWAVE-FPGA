# =============================================================================
# SYNWAVE - tb/model/dab_end_to_end.py
# Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
# CERN-OHL-S-2.0 - see LICENSE
# =============================================================================
"""The check of the whole chain with the other SYNWAVE programs (see tb/run_dab_sim.py): an ETI(NI) stream of SYNWAVE-MUX goes
through the logic, the receiver of dab_receive.py reads the I/Q back into ETI(NI), and SYNWAVE-TOOLS reads both.

The data of the sub-channels are random bytes: simulated, no audio.
"""
from __future__ import annotations

import array
import random
import sys
from pathlib import Path

import dab_receive

FRAMES = 20                                     # CIFs sent through the logic: five transmission frames
# Sub-channel, bit rate and protection of the made-up ensemble.
SUBCHANNELS = ((1, 64, "level = 3"), (2, 32, "level = 1"), (5, 96, "protection = eep-b\nlevel = 2"),
               (7, 48, "protection = uep\nlevel = 3"))
SERVICES = {0x4001: "Radio One", 0x4002: "Radio Two", 0x4003: "Radio Three", 0x4004: "Radio Four"}


def write_configuration(work: Path, *, seed: int = 5150, ident_of_ensemble: str = "4FFF", label_of_ensemble: str = "SYNWAVE Lab",
                        subchannels=SUBCHANNELS, services=None) -> Path:
    """The files of synwave-muxd in `work`; returns its settings file."""
    services = SERVICES if services is None else services
    source = random.Random(seed)
    ensemble = f"[ensemble]\nid = {ident_of_ensemble}\nlabel = {label_of_ensemble}\nshort_label = SYNWAVE\nalarm = off\n"
    settings = "multiplex_file = mux.cfg\neti_file = mux.eti\niq_file = mux.cf32\niq_format = cf32\npace = fast\n"
    settings += f"max_frames = {FRAMES}\ntime_stamps = off\n"
    for ident, rate, protection in subchannels:
        ensemble += f"\n[subchannel {ident}]\nbitrate_kbps = {rate}\n{protection}\n"
        (work / f"input{ident}.bin").write_bytes(source.randbytes(rate * 3 * FRAMES))
        settings += f"input.{ident} = file:input{ident}.bin\n"
    for number, (service, label) in enumerate(services.items()):
        ensemble += f"\n[service {service:X}]\nlabel = {label}\nshort_label = {label.split()[1]}\n"
        kind = "dab" if "uep" in subchannels[number][2] else "dab+"      # DAB audio is the one with unequal protection
        ensemble += f"component = {subchannels[number][0]} {kind}\n"
    (work / "mux.cfg").write_text(ensemble, encoding="ascii")
    (work / "muxd.conf").write_text(settings, encoding="ascii")
    for stale in ("mux.eti", "mux.cf32"):
        (work / stale).unlink(missing_ok=True)
    return work / "muxd.conf"


def likeness(capture: Path, reference: Path) -> float:
    """Error of the logic's I/Q against the floating-point modulator of the multiplexer, after the one complex gain that fits
    best: RMS of the difference over RMS of the reference."""
    ours = dab_receive.read_cs16(capture)
    words = array.array("f")
    words.frombytes(reference.read_bytes())
    theirs = [complex(words[n], words[n + 1]) for n in range(0, len(words), 2)]
    if len(ours) != len(theirs):
        raise SystemExit(f"DAB_SIM=FAIL {len(ours)} samples of the logic and {len(theirs)} of the multiplexer")
    gain = sum(a * b.conjugate() for a, b in zip(ours, theirs, strict=True)) / sum(abs(b) ** 2 for b in theirs)
    error = sum(abs(a - gain * b) ** 2 for a, b in zip(ours, theirs, strict=True))
    return (error / sum(abs(gain * b) ** 2 for b in theirs)) ** 0.5


def check(work: Path, tools: Path) -> None:
    heard = dab_receive.receive(dab_receive.read_cs16(work / "mux.cs16"))
    compare(work, tools, heard)
    error = likeness(work / "mux.cs16", work / "mux.cf32")
    print(f"I/Q of the logic against the modulator of SYNWAVE-MUX: {100 * error:.3f} % RMS; "
          f"constellation of the receiver: {100 * heard.worst_error:.3f} % RMS")
    if error >= 0.01:
        raise SystemExit("DAB_SIM=FAIL end to end: the I/Q is not the one of the multiplexer")
    print(f"END_TO_END=PASS {len(heard.cifs)} CIFs and {len(heard.fics)} FICs equal to the ETI sent (simulation)")


def compare(work: Path, tools: Path, heard, subchannels=SUBCHANNELS, services=None) -> None:
    """What a receiver read against the ETI(NI) the multiplexer wrote in `work`, and SYNWAVE-TOOLS over the result."""
    services = SERVICES if services is None else services
    sys.path.insert(0, str(tools / "src"))
    from synwave_tools import compose, eti, frames  # noqa: PLC0415

    def read(path: Path) -> list:
        data = path.read_bytes()
        return [eti.read_frame(data[at:at + eti.FRAME_BYTES])[0] for at in range(0, len(data), eti.FRAME_BYTES)]

    def require(good: bool, what: str) -> None:
        if not good:
            raise SystemExit(f"DAB_SIM=FAIL end to end: {what}")

    sent = read(work / "mux.eti")
    require(len(sent) == FRAMES, "the multiplexer did not write every frame")
    require(heard.fics == [frame.fic for frame in sent], "the FIC is not the one sent")
    require(len(heard.cifs) == FRAMES - 15, "not as many CIFs as expected were read")
    require(sorted(heard.subchannels) == [s[0] for s in subchannels], "the sub-channels of the FIC are not the ones sent")
    recovered = b""
    for number, cif in enumerate(heard.cifs):
        frame = sent[number]
        for stream in frame.streams:
            require(cif[stream.scid] == stream.data, f"CIF {number}, sub-channel {stream.scid}: the bytes differ")
        streams = [frames.Stream(s.ident, s.start, 0x10 | s.level if s.index >= 0 else 0x20 | s.option << 2 | s.level,
                                 cif[s.ident])
                   for s in sorted(heard.subchannels.values(), key=lambda s: s.start)]
        out = frames.Frame(count=number, count_modulus=250, frame_phase=number % 8, mode_id=1, stat=0xFF, fic=heard.fics[number],
                           tsta=None, mnsc=0xFFFF, sync=eti.FSYNC[number % 2])
        out.streams.extend(streams)
        recovered += compose.eti_frame(out)
    (work / "received.eti").write_bytes(recovered)

    import io  # noqa: PLC0415
    report = eti.analyse(io.BytesIO(recovered))
    text = frames.text_report(report)
    print(text)
    require(report["errors"] == 0, "the analyzer finds errors in the received stream")
    for label in services.values():
        require(label in text, f"the service {label!r} is not in the received stream")
