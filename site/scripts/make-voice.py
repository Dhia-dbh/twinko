"""Records Ko's voice: one clip per line of the tour, read from index.html, so
what is heard is what is written. The build stops if a line has no clip.

    uv venv --python 3.12 env
    uv pip install --python env/bin/python torch torchaudio --index-url https://download.pytorch.org/whl/cpu
    uv pip install --python env/bin/python qwen-tts openai-whisper soundfile
    env/bin/python scripts/make-voice.py [--new] [seed]

After a line has changed, run it as it is: only the lines without a clip are
recorded, in the voice of the clips that are there. To record a line again, take
it out of voice.json first. Qwen3-TTS Base does that: of eight takes that say the
right words and sound like Ko, it keeps the one that ends most like a full stop. With --new, Ko gets a new voice, made by Qwen3-TTS VoiceDesign from
the description below, and every line is recorded again: listen to it before
replacing the clips, since no two runs sound the same.

Both models are Apache-2.0 and run on this computer; Whisper checks the words
and finds where each line starts. It needs ffmpeg and, for a new voice, about
13 GB of free memory. The models are downloaded once (3 GB, or 5 GB for --new).

To use a real voice instead, put your own clips in src/assets/voice under the
same names and set their lengths in voice.json.
"""
import json
import re
import subprocess
import sys
import tempfile
from difflib import SequenceMatcher
from pathlib import Path

import librosa
import numpy as np
import soundfile as sf
import torch
import whisper
from qwen_tts import Qwen3TTSModel

VOICE = (
    "A warm, cheerful young woman talking to a friend. Natural, relaxed, conversational American English, "
    "softly smiling, lively intonation. Close, clean studio recording. Unhurried, with a short pause after each sentence."
)
SITE = Path(__file__).resolve().parent.parent
OUT = SITE / "src/assets/voice"
NEW = "--new" in sys.argv
SEED = next((int(a) for a in sys.argv[1:] if a.isdigit()), 7)
TAKES = 8


def tour_lines() -> list[str]:
    html = (SITE / "index.html").read_text()
    stops = re.findall(r'<div class="stop">(.*?)</div>', html, re.S)
    return [line for s in stops for line in re.findall(r"<span(?: hidden)?>(.*?)</span>", s)]


def spoken(line: str) -> str:
    return line.replace("’", "'")


def load(model: str) -> Qwen3TTSModel:
    torch.manual_seed(SEED)
    return Qwen3TTSModel.from_pretrained(f"Qwen/Qwen3-TTS-12Hz-{model}", device_map="cpu", dtype=torch.float32)


def record(lines: list[str]) -> tuple[np.ndarray, int]:
    """All the lines in one breath, so they sound like one conversation."""
    tts = load("1.7B-VoiceDesign")
    # Into sound a few seconds at a time: all at once takes 20 GB.
    decoder = tts.model.speech_tokenizer.model.decoder
    whole = type(decoder).chunked_decode
    decoder.chunked_decode = lambda codes, **_: whole(decoder, codes, chunk_size=50, left_context_size=25)
    with torch.inference_mode():
        sound, rate = tts.generate_voice_design(
            text=spoken(" ".join(lines)), instruct=VOICE, language="English", max_new_tokens=900
        )
    return sound[0], rate


def letters(s: str) -> str:
    return re.sub(r"[^a-z]", "", s.lower())


def hear(x: np.ndarray, rate: int) -> dict:
    global ears
    ears = ears or whisper.load_model("medium", device="cpu")
    with tempfile.NamedTemporaryFile(suffix=".wav") as t:
        sf.write(t.name, x, rate)
        return ears.transcribe(t.name, language="en", word_timestamps=True, fp16=False)


ears = None


def landing(x: np.ndarray, rate: int) -> float:
    """How far the pitch falls at the end, in semitones below the last second's
    middle, less any turn back up. A sentence that stops high sounds cut off."""
    pitch, voiced, _ = librosa.pyin(x, fmin=110, fmax=520, sr=rate, frame_length=1024, hop_length=128)
    notes = 12 * np.log2(pitch[voiced & ~np.isnan(pitch)])
    second, moment = int(rate / 128), int(0.06 * rate / 128)
    last = np.median(notes[-moment:])
    low = min(np.median(notes[k : k + moment]) for k in range(max(0, len(notes) - 5 * moment), len(notes) - moment + 1))
    return float(np.median(notes[-second:]) - last - 2 * (last - low))


def in_same_voice(lines: list[str], clips: dict) -> list[tuple[np.ndarray, int]]:
    """Each of `lines` on its own, in the voice of the recorded `clips`."""
    known = [line for line in clips if clips[line]["seconds"] > 1.2][:6]
    pieces = []
    for line in known:
        with tempfile.NamedTemporaryFile(suffix=".wav") as t:
            subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", OUT / clips[line]["file"], t.name], check=True)
            y, rate = sf.read(t.name, dtype="float32")
        pieces += [y, np.zeros(int(0.25 * rate), dtype="float32")]
    tts = load("0.6B-Base")
    sample = (np.concatenate(pieces), rate)
    voice = tts.create_voice_clone_prompt(ref_audio=sample, ref_text=spoken(" ".join(known)))

    def likeness(y: np.ndarray, rate: int) -> float:
        mine = tts.create_voice_clone_prompt(ref_audio=(y, rate), x_vector_only_mode=True)
        a, b = (v[0].ref_spk_embedding.flatten() for v in (mine, voice))
        return float(torch.cosine_similarity(a, b, dim=0))

    out = []
    for line in lines:
        with torch.inference_mode():
            takes = []
            for _ in range(0, TAKES, 4):  # four at a time, for the memory
                more, rate = tts.generate_voice_clone(
                    text=[spoken(line)] * 4, language="English", voice_clone_prompt=voice * 4, max_new_tokens=120
                )
                takes += more
        good = []
        for y in takes:
            heard, like, fall = hear(y, rate)["text"].strip(), likeness(y, rate), landing(y, rate)
            print(f"  {len(y) / rate:.2f} s, likeness {like:.3f}, falls {fall:.1f}: {heard}", flush=True)
            # Some takes stop before the last sound has died away.
            faded = np.abs(y[-int(0.04 * rate) :]).max() < 0.03 * np.abs(y).max()
            if letters(heard) == letters(line) and faded:
                good.append((like, fall, y))
        if not good:
            sys.exit(f"No take says “{line}” to the end. Try another seed.")
        near = max(g[0] for g in good) - 0.015
        # A question may well end high.
        best = max((g for g in good if g[0] >= near), key=lambda g: g[0] if line.endswith("?") else g[1])
        out.append((best[2], rate))
    return out


def cuts(x: np.ndarray, rate: int, level: np.ndarray, lines: list[str]) -> list[int]:
    """Where to cut between lines: the quietest spot between the last word of
    one and the first of the next, as timed by Whisper."""
    heard = hear(x, rate)
    timed = [(c, w["start"], w["end"]) for s in heard["segments"] for w in s["words"] for c in letters(w["word"])]
    said, wanted = "".join(c for c, *_ in timed), "".join(map(letters, lines))
    # Small differences are spelling ("Co" for Ko) or ease ("Wanna"): the lines
    # still line up. Anything more, and words are missing or wrong.
    match = SequenceMatcher(None, said, wanted, autojunk=False)
    print(f"Heard: {heard['text'].strip()}")
    if match.ratio() < 0.97:
        sys.exit("Those are not the tour's words. Try another seed.")
    same = {b + k: a + k for a, b, size in match.get_matching_blocks() for k in range(size)}
    out, n = [0], 0
    for line in lines[:-1]:
        n += len(letters(line))
        last = next(same[k] for k in range(n - 1, -1, -1) if k in same)
        first = next(same[k] for k in range(n, len(wanted)) if k in same)
        a, b = int((timed[last][2] - 0.12) * rate), int((timed[first][1] + 0.12) * rate)
        out.append(a + int(np.argmin(level[a:b])))
    return [*out, len(x)]


def loudness(x: np.ndarray, rate: int) -> np.ndarray:
    frame = int(rate * 0.02)
    return np.sqrt(np.convolve(x**2, np.ones(frame) / frame, "same"))


def save(line: str, x: np.ndarray, rate: int, floor: float) -> dict:
    """`x` trimmed to the words, faded at both ends, and as loud as the others."""
    on = np.flatnonzero(loudness(x, rate) > floor)
    y = x[max(0, on[0] - int(0.03 * rate)) : on[-1] + int(0.09 * rate)].copy()
    for fade, part in ((0.008, slice(None)), (0.05, slice(None, None, -1))):
        k = int(fade * rate)
        y[part][:k] *= np.linspace(0, 1, k)
    y *= 10 ** (-19 / 20) / np.sqrt((y**2).mean())
    y *= min(1, 0.89 / np.abs(y).max())
    file = re.sub(r"[^a-z0-9]+", "-", re.sub("[’']", "", line.lower())).strip("-") + ".mp3"
    with tempfile.NamedTemporaryFile(suffix=".wav") as t:
        sf.write(t.name, y, rate)
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", t.name, "-b:a", "80k", OUT / file], check=True)
    print(f"{len(y) / rate:.2f} {line}")
    return {"file": file, "seconds": round(len(y) / rate, 2)}


def main() -> None:
    lines = tour_lines()
    index = OUT / "voice.json"
    clips = {} if NEW else json.loads(index.read_text())
    missing = [line for line in lines if line not in clips]
    if NEW:
        x, rate = record(lines)
        at = cuts(x, rate, loudness(x, rate), lines)
        floor = np.sqrt((x**2).mean()) * 0.03
        made = [(x[a:b], rate, floor) for a, b in zip(at, at[1:])]
    elif missing:
        made = [(x, rate, np.sqrt((x**2).mean()) * 0.03) for x, rate in in_same_voice(missing, clips)]
    else:
        return print("Every line has its clip.")
    for line, take in zip(missing, made):
        clips[line] = save(line, *take)
    clips = {line: clips[line] for line in lines}
    index.write_text(json.dumps(clips, indent=1, ensure_ascii=False) + "\n")
    for old in OUT.glob("*.mp3"):
        if old.name not in {c["file"] for c in clips.values()}:
            old.unlink()


if __name__ == "__main__":
    main()
