#!/usr/bin/env python3
"""Makes the website's sample library and the tour's photos.

Sources: generated people (scripts/people, see its README) and the Unsplash
landscapes that ship with Pop!_OS (package pop-wallpapers). Each "burst" is one
picture re-framed, tilted and re-exposed, as retakes are, and spoilt the way
snapshots are (mishaps.py): a blink, a finger over the lens, a shaken hand. Dates and places are
made up, and written as EXIF so the demo reads them the way it reads a
visitor's own photos.

    python3 scripts/make-samples.py [/usr/share/backgrounds/pop]
"""
import json
import math
import sys
from concurrent.futures import ProcessPoolExecutor
from datetime import datetime, timedelta
from pathlib import Path

from PIL import Image, ImageEnhance, ImageFilter

import mishaps

SRC = Path(sys.argv[1] if len(sys.argv) > 1 else "/usr/share/backgrounds/pop")
OUT = Path(__file__).resolve().parent.parent / "src" / "assets"

# scene: file, aspect, crop centre and width (share of the frame's height),
#        when, where, seconds between shots, shots.
# shot:  dx, dy (share of the crop), zoom, tilt in degrees, exposure, blur,
#        and what else went wrong, if anything
STEADY = (0, 0, 1.0, 0, 1.0, 0)
# Where the eyes are in people/selfie.jpg.
SELFIE_EYES = [(281, 410, 38, -15, 13), (418, 411, 37, -14, 12)]
SCENES = [
    ("selfie", "people/selfie", 3 / 4, (0.40, 0.52, 1.0), "2026-10-12 10:21:40", (37.78, -25.50), 4,
     [(.02, .02, 1.04, -2.0, 1.0, 0, 'blink'), STEADY, (.34, .16, 1.22, 13.0, 1.34, 0)]),
    ("friends", "people/friends", 4 / 3, (0.50, 0.44, 1.0), "2026-10-04 16:48:02", (44.12, 4.08), 6,
     [(.16, .10, 1.18, -15.0, .58, 0), (-.03, .03, 1.08, 1.5, 1.08, 0), STEADY, (.0, .0, 1.03, 1.4, .96, 0, 'finger')]),
    ("duo", "people/duo", 4 / 3, (0.45, 0.52, 1.0), "2026-09-26 13:05:18", None, 7,
     [STEADY, (.05, .05, 1.12, -2.4, 1.10, 0)]),
    ("couple", "people/couple", 3 / 4, (0.53, 0.54, 1.0), "2026-09-12 18:32:55", (38.70, -9.42), 5,
     [(.26, .10, 1.22, 11.0, .62, 0), STEADY, (-.06, .03, 1.06, -2.6, 1.0, 0, 'shake')]),
    ("jump", "people/jump", 4 / 3, (0.50, 0.46, 1.0), "2026-08-15 20:41:09", None, 3,
     [(.10, .13, 1.16, -9.0, .85, 0, 'shake'), STEADY, (-.03, -.05, 1.10, 2.2, 1.10, 0)]),
    ("dog", "people/dog", 3 / 4, (0.52, 0.52, 1.0), "2026-02-08 11:14:33", None, 3,
     [STEADY, (.20, .04, 1.14, 11.0, 1.06, 0, 'shake'), (-.08, -.06, 1.06, -2.4, .94, 0)]),
    ("mountain", "benjamin-voros-250200", 3 / 4, (0.40, 0.56, 0.86), "2026-01-18 10:07:12", (46.47, 11.77), 4,
     [(-.05, .03, 1.03, -1.2, .93, 0), STEADY, (.06, -.03, .97, .8, 1.09, 0), (.02, .05, 1.05, 1.6, .98, 2.2)]),
    ("orchard", "people/orchard", 3 / 4, (0.55, 0.52, 1.0), "2025-09-21 15:26:47", (47.66, 9.35), 6,
     [(.08, .04, 1.10, 2.6, .92, 0), STEADY, (-.06, -.05, 1.12, -2.0, 1.09, 0)]),
    # On their own: nothing here should pair with anything.
    ("campfire", "people/campfire", 4 / 3, (0.50, 0.60, 1.0), "2026-10-03 21:14:47", (44.12, 4.08), 0, [STEADY]),
    ("moon", "tim-mccartney-39907", 3 / 4, (0.50, 0.50, 0.84), "2025-12-04 22:10:05", None, 0, [STEADY]),
    ("stars", "ahmadreza-sajadi-10140-edit", 3 / 4, (0.40, 0.50, 1.0), "2025-08-12 23:52:08", None, 0, [STEADY]),
]
# Forwarded copies: small, and stripped of date and place.
COPIES = [("duo", 0, "IMG-WA0012.jpg"), ("dog", 2, "IMG-WA0007.jpg")]
FIRST_FRAME = 412


def frame(src, aspect, crop, shot, height):
    cx, cy, share = crop
    dx, dy, zoom, tilt, light, blur, *wrong = shot
    if "blink" in wrong:
        src = mishaps.blink(src, SELFIE_EYES)
    h = src.height * share * 0.90  # leaves room to re-frame
    w = h * aspect
    if w > src.width * 0.94:
        w = src.width * 0.94
        h = w / aspect
    w, h = w / zoom, h / zoom
    x, y = src.width * cx + dx * w, src.height * cy + dy * h
    # Keep the tilted crop inside the picture.
    a = math.radians(abs(tilt))
    hw = (w * math.cos(a) + h * math.sin(a)) / 2
    hh = (h * math.cos(a) + w * math.sin(a)) / 2
    x = min(max(x, hw), src.width - hw)
    y = min(max(y, hh), src.height - hh)
    big = src.crop((int(x - hw), int(y - hh), int(x + hw), int(y + hh)))
    if tilt:
        big = big.rotate(tilt, Image.BICUBIC)
    bw, bh = big.size
    im = big.crop((int((bw - w) / 2), int((bh - h) / 2), int((bw + w) / 2), int((bh + h) / 2)))
    im = im.resize((round(height * aspect), height), Image.LANCZOS)
    if light != 1:
        im = ImageEnhance.Brightness(im).enhance(light)
    if "shake" in wrong:
        im = mishaps.shake(im, 0.022)
    if "finger" in wrong:
        im = mishaps.finger(im)
    if blur:
        im = im.filter(ImageFilter.GaussianBlur(blur * height / 1200))
    return im


def dms(v):
    v = abs(v)
    d = int(v)
    m = int((v - d) * 60)
    return (float(d), float(m), round((v - d - m / 60) * 3600, 2))


def exif_for(when, place):
    e = Image.Exif()
    e[0x0110] = "TwinKO sample"
    e.get_ifd(0x8769)[0x9003] = when.strftime("%Y:%m:%d %H:%M:%S")
    if place:
        g = e.get_ifd(0x8825)
        g[1], g[2] = "N" if place[0] >= 0 else "S", dms(place[0])
        g[3], g[4] = "E" if place[1] >= 0 else "W", dms(place[1])
    return e


def make(job):
    name, file, aspect, crop, when, place, gap, shots, first = job
    people = file.startswith("people/")
    src = Image.open((Path(__file__).parent if people else SRC) / f"{file}.jpg")
    src.draft("RGB", (2600, 2600))
    src = src.convert("RGB")
    t0 = datetime.fromisoformat(when)
    entries = []
    for i, shot in enumerate(shots):
        t = t0 + timedelta(seconds=gap * i)
        long_side = 1024 if people else 1280
        height = long_side if aspect < 1 else round(long_side / aspect)
        im = frame(src, aspect, crop, shot, height)
        out = f"IMG_{first + i:04d}.jpg"
        # TwinKO suggests the largest file among equals: let that be the good take.
        im.save(OUT / "samples" / out, quality=86 if shot == STEADY else 72, optimize=True, progressive=True, exif=exif_for(t, place))
        entries.append({"file": out, "scene": name})
        small = im.resize((round(560 * aspect), 560), Image.LANCZOS)
        small.save(OUT / "tour" / f"{name}-{i + 1}.webp", quality=70, method=6)
        for scene, k, copy in COPIES:
            if scene == name and k == i:
                im.resize((round(im.width * .55), round(im.height * .55)), Image.LANCZOS).save(
                    OUT / "samples" / copy, quality=62)
                entries.append({"file": copy, "scene": name})
    return entries


if __name__ == "__main__":
    for d in ("samples", "tour"):
        (OUT / d).mkdir(parents=True, exist_ok=True)
        for old in (OUT / d).iterdir():
            old.unlink()
    jobs, n = [], FIRST_FRAME
    # Camera numbering follows the clock.
    order = sorted(SCENES, key=lambda s: s[4])
    for s in order:
        jobs.append((*s, n))
        n += len(s[7]) + 3
    with ProcessPoolExecutor(4) as pool:
        made = [e for es in pool.map(make, jobs) for e in es]
    (OUT / "samples" / "expected.json").write_text(json.dumps(made, indent=1) + "\n")
    print(len(made), "photos")
