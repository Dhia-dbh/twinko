"""Sanity-check the embedding models on synthetic near-duplicates.

For each image in the given folders, make "burst-like" variants (small shift and
crop, exposure change, slight tilt, JPEG re-compression) and compare their cosine
similarity with the similarity between unrelated images.  Prints, per model, the
similarity distributions and the threshold that best separates them.

    python tools/eval_similarity.py /usr/share/backgrounds
"""
import io
import json
import pathlib
import random
import sys
import time

import numpy as np
import onnxruntime as ort
from PIL import Image, ImageEnhance

MODELS = pathlib.Path(__file__).resolve().parent.parent / "app" / "assets" / "models"


def variants(img: Image.Image, rng: random.Random):
    w, h = img.size
    dx, dy = int(w * rng.uniform(0.03, 0.08)), int(h * rng.uniform(0.03, 0.08))
    yield img.crop((dx, dy, w - dx // 2, h - dy // 2))                   # recomposed
    yield ImageEnhance.Brightness(img).enhance(rng.uniform(0.75, 1.25))   # exposure
    yield img.rotate(rng.uniform(-4, 4), resample=Image.BICUBIC, expand=False).crop((w // 20, h // 20, w - w // 20, h - h // 20))
    buf = io.BytesIO()
    img.resize((w // 3, h // 3)).save(buf, "JPEG", quality=55)            # re-shared copy
    yield Image.open(buf).convert("RGB")


def preprocess(img: Image.Image, cfg) -> np.ndarray:
    # Same as the app: resize shorter side to `size`, centre-crop, normalise.
    s = cfg["size"]
    w, h = img.size
    r = s / min(w, h)
    img = img.resize((max(s, round(w * r)), max(s, round(h * r))), Image.BILINEAR)
    w, h = img.size
    l, t = (w - s) // 2, (h - s) // 2
    a = np.asarray(img.crop((l, t, l + s, t + s)), dtype=np.float32) / 255.0
    a = (a - cfg["mean"]) / cfg["std"]
    return a.transpose(2, 0, 1)[None].astype(np.float32)


def dhash(img: Image.Image) -> int:
    g = np.asarray(img.convert("L").resize((9, 8), Image.BILINEAR), dtype=np.int16)
    bits = (g[:, 1:] > g[:, :-1]).flatten()
    return int("".join("1" if b else "0" for b in bits), 2)


def best_threshold(pos, neg):
    cands = sorted(set(pos) | set(neg))
    best = max(cands, key=lambda t: sum(p >= t for p in pos) + sum(n < t for n in neg))
    acc = (sum(p >= best for p in pos) + sum(n < best for n in neg)) / (len(pos) + len(neg))
    return best, acc


def main(folders):
    rng = random.Random(0)
    paths = sorted(p for f in folders for p in pathlib.Path(f).rglob("*")
                   if p.suffix.lower() in {".jpg", ".jpeg", ".png", ".webp"} and p.stat().st_size > 50_000)[:40]
    groups = []
    for p in paths:
        img = Image.open(p).convert("RGB")
        img.thumbnail((1024, 1024))
        groups.append([img, *variants(img, rng)])
    print(f"{len(groups)} source images, {sum(len(g) for g in groups)} total")

    manifest = json.loads((MODELS / "manifest.json").read_text())
    for tier, cfg in manifest.items():
        path = MODELS / cfg["file"]
        if not path.exists():
            path = MODELS.parent.parent.parent / "models" / cfg["file"]
        if not path.exists():
            continue
        sess = ort.InferenceSession(str(path), providers=["CPUExecutionProvider"])
        t0 = time.perf_counter()
        embs = []
        for g in groups:
            out = cfg.get("output", "embedding")
            e = np.concatenate([sess.run([out], {"pixel_values": preprocess(i, cfg)})[0] for i in g])
            if e.ndim == 3:
                e = e[:, 0]  # CLS token of last_hidden_state
            embs.append(e / np.linalg.norm(e, axis=1, keepdims=True))
        dt = (time.perf_counter() - t0) / sum(len(g) for g in groups) * 1000
        pos = [float(e[0] @ e[k]) for e in embs for k in range(1, len(e))]
        # Skip source pairs that are themselves duplicates (same wallpaper at two resolutions).
        neg = [float(embs[i][0] @ embs[j][0]) for i in range(len(embs)) for j in range(i + 1, len(embs))
               if bin(dhash(groups[i][0]) ^ dhash(groups[j][0])).count("1") > 8]
        t, acc = best_threshold(pos, neg)
        print(f"[{tier:8s}] {cfg['file']:24s} {dt:6.1f} ms/img  "
              f"near-dup p5/median {np.percentile(pos, 5):.3f}/{np.median(pos):.3f}  "
              f"different p99/max/median {np.percentile(neg, 99):.3f}/{max(neg):.3f}/{np.median(neg):.3f}  -> threshold {t:.3f} acc {acc:.3f}")

    hashes = [[dhash(i) for i in g] for g in groups]
    pos = [64 - bin(h[0] ^ h[k]).count("1") for h in hashes for k in range(1, len(h))]
    neg = [64 - bin(hashes[i][0] ^ hashes[j][0]).count("1") for i in range(len(hashes)) for j in range(i + 1, len(hashes))]
    t, acc = best_threshold(pos, neg)
    print(f"[dhash   ] 64-bit matching bits: near-dup min {min(pos)} median {np.median(pos)}  "
          f"different max {max(neg)} median {np.median(neg)}  -> threshold {t} acc {acc:.3f}")


if __name__ == "__main__":
    main(sys.argv[1:] or ["/usr/share/backgrounds"])
