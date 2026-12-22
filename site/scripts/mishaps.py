"""What goes wrong in real snapshots, for make-samples.py: a blink, a finger
over the lens, a shaken hand. The people are generated, so no real face is
altered."""
import numpy as np
from PIL import Image, ImageFilter


def _smooth(x, lo, hi):
    u = np.clip((x - lo) / (hi - lo), 0, 1)
    return u * u * (3 - 2 * u)


def blink(im, eyes):
    """Closes `eyes`: (centre x, centre y, half width, lid top, lash line) in
    pixels, the last two as offsets from the centre. The skin above the eye is
    drawn down over it, and lashes follow the lower rim."""
    a = np.asarray(im).astype(np.float32)
    H, W = a.shape[:2]
    for cx, cy, half, up, down in eyes:
        x0, x1 = int(cx - half * 1.3), int(cx + half * 1.3)
        y0, y1 = int(cy + up * 1.7), int(cy + down * 2.2)
        ys, xs = np.mgrid[y0:y1, x0:x1].astype(np.float32)
        u = (xs - cx) / half
        bow = np.clip(1 - u * u, 0, 1)
        lash = cy + down * (0.25 + 0.75 * bow)  # the closed rim, bowed down
        lid = cy + up * (0.35 + 0.65 * bow)  # the crease above the eye
        # Skin: the strip just above the crease, stretched down to the lashes.
        k = np.clip((ys - lid) / np.maximum(lash - lid, 1), 0, 1.6)
        strip = abs(up) * 0.28
        sy = np.clip(lid - strip + k * strip * 0.8, 0, H - 2)
        i = sy.astype(int)
        f = (sy - i)[..., None]
        xi = xs.astype(int)
        skin = a[i, xi] * (1 - f) + a[i + 1, xi] * f
        # Below the lashes, the cheek is pulled up instead.
        cheek_y = np.clip(cy + down * 1.9 + (ys - lash) * 0.3, 0, H - 1).astype(int)
        under = _smooth(ys - lash, -1, down * 0.5)[..., None]
        skin = skin * (1 - under) + a[cheek_y, xi] * under
        # The crease is in shade; a closed lid is nearer the cheek in tone.
        cheek = a[int(cy + down * 2.4):int(cy + down * 3.2), int(cx - half * 0.5):int(cx + half * 0.5)].mean((0, 1))
        skin = skin * 0.45 + cheek * 0.90 * 0.55
        # The lid is a ball: lit in its middle, darker towards the lashes.
        ball = 1.03 + 0.05 * np.sin(np.clip(k, 0, 1) * np.pi) - 0.10 * np.clip(k, 0, 1) ** 3
        skin = skin * ball[..., None]
        d = np.abs(ys - lash)
        thick = half * (0.035 + 0.05 * bow)
        line = np.exp(-((d / thick) ** 2)) * _smooth(1.12 - np.abs(u), 0, 0.22) * 0.88
        skin = skin * (1 - line[..., None]) + np.array([44, 28, 24], np.float32) * line[..., None]
        hole = _smooth(1.22 - np.abs(u), 0, 0.2) * _smooth(ys - lid, -abs(up) * 0.25, abs(up) * 0.1) * (1 - _smooth(ys - lash, down * 0.6, down * 1.2))
        a[y0:y1, x0:x1] = a[y0:y1, x0:x1] * (1 - hole[..., None]) + skin * hole[..., None]
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))


def finger(im, tip=(0.80, 0.50), root=(1.25, 1.25), width=0.44):
    """A fingertip over the lens, too near to be sharp: `tip` and `root` as
    shares of the frame, `width` as a share of its height."""
    a = np.asarray(im).astype(np.float32)
    H, W = a.shape[:2]
    ys, xs = np.mgrid[0:H, 0:W].astype(np.float32)
    p = np.array([tip[0] * W, tip[1] * H])
    q = np.array([root[0] * W, root[1] * H])
    d = q - p
    k = np.clip(((xs - p[0]) * d[0] + (ys - p[1]) * d[1]) / (d @ d), 0, 1)
    dist = np.hypot(xs - p[0] - k * d[0], ys - p[1] - k * d[1]) / (width * H * (1 + 0.35 * k))
    side = ((xs - p[0]) * d[1] - (ys - p[1]) * d[0]) / np.hypot(*d) / (width * H)
    cover = 1 - _smooth(dist, 0.62, 1.12)
    # Light glows red through the edge of a finger; its middle is in shade.
    core, rim = np.array([176, 116, 94], np.float32), np.array([206, 112, 84], np.float32)
    skin = core + (rim - core) * _smooth(dist, 0.35, 1.0)[..., None]
    skin = skin * (1.0 + 0.26 * np.clip(side, -1, 1) - 0.22 * k)[..., None]
    a = a * (1 - 0.10 * (1 - _smooth(dist, 1.0, 2.0)))[..., None]
    a = a * (1 - cover[..., None]) + skin * cover[..., None]
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))


def shake(im, length, angle=20):
    """Smears the picture along `angle`, `length` a share of its height."""
    a = np.asarray(im).astype(np.float32)
    n = max(2, int(length * a.shape[0]))
    dx, dy = np.cos(np.radians(angle)), np.sin(np.radians(angle))
    total = np.zeros_like(a)
    for i in range(n):
        s = i - n / 2
        total += np.roll(a, (round(s * dy), round(s * dx)), (0, 1))
    m = n // 2 + 1
    out = Image.fromarray(np.clip(total / n, 0, 255).astype(np.uint8))
    return out.crop((m, m, out.width - m, out.height - m)).resize(im.size, Image.LANCZOS)
