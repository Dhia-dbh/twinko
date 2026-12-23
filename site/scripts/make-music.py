"""Writes the music that plays under Ko's voice: an original loop of 16 bars,
all of it made here, so there is nothing to license.

    python3 scripts/make-music.py

A kalimba tune over soft electric piano chords, a round bass and a shaker, in F.
It needs numpy, scipy and ffmpeg, and always gives the same sound.

The file holds a little more than one loop: MP3 adds silence at both ends, so
src/voice.ts loops between two points inside it, LEAD seconds in and one LOOP
apart. Keep both in step with music.json, which this also writes.
"""
import json
import subprocess
import tempfile
from pathlib import Path

import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, sosfilt

RATE = 44100
BEAT = 60 / 100
BARS = 16
LOOP = BARS * 4 * BEAT
LEAD = 0.5
SWING = 0.06
OUT = Path(__file__).parent.parent / "src/assets/music"

size = round(LOOP * RATE)
rng = np.random.default_rng(7)
mix = np.zeros(size)


def add(sound: np.ndarray, beat: float, gain: float):
    """Puts `sound` in at `beat`; what rings past the end wraps to the start."""
    off = SWING if beat % 1 == 0.5 else 0
    at = round((beat + off) * BEAT * RATE)
    np.add.at(mix, (at + np.arange(len(sound))) % size, sound * gain)


def hz(note: float) -> float:
    return 440 * 2 ** ((note - 69) / 12)


def tone(note: float, seconds: float, partials, attack=0.004) -> np.ndarray:
    """Sine partials as (ratio, level, decay seconds)."""
    t = np.arange(round(seconds * RATE)) / RATE
    s = sum(a * np.sin(2 * np.pi * hz(note) * r * t) * np.exp(-t / d) for r, a, d in partials)
    fade = np.minimum(1, (seconds - t) / 0.05)
    return s * np.minimum(1, t / attack) * fade


def kalimba(n):
    return tone(n, 1.8, [(1, 1, 0.45), (2, 0.18, 0.25), (5.4, 0.07, 0.05)])


def keys(n):
    return tone(n, 2.6, [(1, 1, 0.9), (2, 0.22, 0.5), (3, 0.06, 0.25)], attack=0.018)


def bass(n):
    return tone(n, 1.4, [(1, 1, 0.55), (2, 0.35, 0.3), (3, 0.1, 0.15)], attack=0.012)


def shaker():
    t = np.arange(round(0.09 * RATE)) / RATE
    noise = sosfilt(butter(2, [5000, 10000], "bandpass", fs=RATE, output="sos"), rng.standard_normal(len(t)))
    return noise * np.minimum(1, t / 0.012) * np.exp(-t / 0.022)


# Bass note, then the chord, bar by bar.
F, AM, BB, C, DM, GM = (
    (41, (57, 60, 64, 67)),
    (45, (55, 60, 64, 67)),
    (46, (57, 58, 62, 65)),
    (48, (55, 58, 62, 64)),
    (50, (57, 60, 62, 65)),
    (43, (58, 62, 65, 69)),
)
CHORDS = [F, DM, BB, C, F, AM, GM, C, BB, C, AM, DM, GM, C, F, C]

# The tune: (beat in the bar, note). It leaves room, so it never competes.
TUNE = [
    [(0, 72), (1.5, 76), (2.5, 77)], [(0, 81), (1.5, 77)],
    [(0, 74), (1.5, 77), (2.5, 81)], [(0, 79)],
    [(0, 72), (1.5, 76), (2.5, 77)], [(0, 84), (1.5, 79)],
    [(0, 82), (1.5, 81), (2.5, 77)], [(0, 79), (2.5, 76)],
    [(0, 77), (1.5, 81), (2.5, 82)], [(0, 84), (1.5, 82)],
    [(0, 79), (1.5, 76), (2.5, 72)], [(0, 77)],
    [(0, 74), (1.5, 77), (2.5, 82)], [(0, 79), (1.5, 76), (2.5, 74)],
    [(0, 77), (1.5, 72)], [(2.5, 72), (3.5, 74)],
]

for bar, ((root, chord), tune) in enumerate(zip(CHORDS, TUNE)):
    b = bar * 4
    add(bass(root), b, 0.30)
    add(bass(root), b + 2.5, 0.20)
    for beat, gain in ((0, 0.085), (1.5, 0.06), (3, 0.05)):
        for i, n in enumerate(chord):
            add(keys(n), b + beat, gain * (1 - 0.06 * i))
    for beat, n in tune:
        add(kalimba(n), b + beat, 0.24)
    for half in range(8):
        add(shaker(), b + half / 2, 0.05 if half % 2 else 0.025)

# A small room, wrapped round like the notes, so the loop has no seam.
room = np.zeros(size)
for delay, gain in ((0.031, 0.22), (0.047, 0.18), (0.071, 0.14), (0.113, 0.10), (0.167, 0.07), (0.241, 0.045)):
    room += np.roll(mix, round(delay * RATE)) * gain
mix += room
mix *= 0.5 / np.abs(mix).max()

lead = round(LEAD * RATE)
whole = np.concatenate([mix[-lead:], mix, mix[:lead]])
OUT.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory() as tmp:
    wav = Path(tmp) / "loop.wav"
    wavfile.write(wav, RATE, (whole * 32767).astype(np.int16))
    subprocess.run(
        ["ffmpeg", "-v", "error", "-y", "-i", wav, "-map_metadata", "-1", "-b:a", "64k", OUT / "loop.mp3"], check=True
    )
(OUT / "music.json").write_text(json.dumps({"start": LEAD, "end": LEAD + size / RATE}) + "\n")
