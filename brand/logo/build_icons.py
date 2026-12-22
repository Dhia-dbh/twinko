"""Draws the TwinKO icon, Ko's smiling face, for every place that needs a file.

Run: python3 brand/logo/build_icons.py   (needs Pillow)

Writes ko-icon.svg next to this file, the Android launcher icons and the
Windows app_icon.ico. The same shapes are drawn by app/lib/ui/brand.dart, the
two ic_launcher_*.xml drawables and site/public/favicon.svg.
"""
from pathlib import Path

from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
APP = HERE.parent.parent / "app"
FILM, PAPER, INK, BLUSH = "#0F0F10", "#F4F1EA", "#161616", "#EDB9AE"
# On the mark's 256 grid; the tile is 24..232 with a corner radius of 56.
EYE = ((68, 130), (90, 100), (112, 130), 15)
SMILE = ((108, 176), (128, 198), (148, 176), 11)
CROSS = (((145, 101), (187, 143)), ((187, 101), (145, 143)), 23)
CHEEKS = ((66, 168), (190, 168))


def curve(d, k, off, c):
    a, b, e, width = c
    pts = [((1 - t) ** 2 * a[i] + 2 * t * (1 - t) * b[i] + t * t * e[i]) for t in [n / 60 for n in range(61)] for i in (0, 1)]
    r = width * k / 2
    for x, y in zip(pts[::2], pts[1::2]):
        x, y = off + x * k, off + y * k
        d.ellipse((x - r, y - r, x + r, y + r), fill=INK)


def draw(size, tile, corner):
    """`tile` is the face's share of the icon, `corner` the ground's radius."""
    n = 8 if size < 200 else 4
    s = size * n
    im = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((0, 0, s - 1, s - 1), corner * s, fill=FILM)
    k = tile * s / 208
    off = s / 2 - 128 * k
    d.rounded_rectangle((off + 24 * k, off + 24 * k, off + 232 * k, off + 232 * k), 56 * k, fill=PAPER)
    for x, y in CHEEKS:
        d.ellipse((off + (x - 17) * k, off + (y - 9) * k, off + (x + 17) * k, off + (y + 9) * k), fill=BLUSH)
    curve(d, k, off, EYE)
    curve(d, k, off, SMILE)
    r = CROSS[2] * k / 2
    for (x1, y1), (x2, y2) in CROSS[:2]:
        a, b = (off + x1 * k, off + y1 * k), (off + x2 * k, off + y2 * k)
        d.line((a, b), fill=INK, width=round(2 * r))
        for x, y in (a, b):
            d.ellipse((x - r, y - r, x + r, y + r), fill=INK)
    return im.resize((size, size), Image.LANCZOS)


SVG = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" role="img" aria-labelledby="t"><title id="t">TwinKO</title>
<rect width="256" height="256" rx="70" fill="{FILM}"/>
<rect x="24" y="24" width="208" height="208" rx="56" fill="{PAPER}"/>
<g fill="{BLUSH}"><ellipse cx="66" cy="168" rx="17" ry="9"/><ellipse cx="190" cy="168" rx="17" ry="9"/></g>
<g fill="none" stroke="{INK}" stroke-linecap="round">
<path stroke-width="15" d="M68 130Q90 100 112 130"/>
<path stroke-width="23" d="M145 101L187 143M187 101L145 143"/>
<path stroke-width="11" d="M108 176Q128 198 148 176"/>
</g></svg>
"""

if __name__ == "__main__":
    (HERE / "ko-icon.svg").write_text(SVG)
    res = APP / "android/app/src/main/res"
    for name, size in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        draw(size, 0.66, 0.21).save(res / f"mipmap-{name}/ic_launcher.png", optimize=True)
    # Small sizes on a taskbar need the face as large as it goes.
    sizes = [16, 24, 32, 48, 64, 128, 256]
    images = [draw(s, 0.88 if s < 64 else 0.8, 0.25) for s in sizes]
    images[-1].save(APP / "windows/runner/resources/app_icon.ico", sizes=[(s, s) for s in sizes], append_images=images[:-1])
    print("icons drawn")
