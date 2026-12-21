"""Builds the round-1 TwinKO logo concepts as SVG (black on transparent).

Run: python3 build.py   (writes the SVGs next to this file)
"""
import math
from pathlib import Path

OUT = Path(__file__).parent
INK = "#111"


def svg(w, h, title, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" '
            f'role="img" aria-labelledby="t"><title id="t">{title}</title>\n{body}\n</svg>\n')


def rrect(x, y, w, h, r):
    """Rounded rectangle as a clockwise path."""
    return (f"M{x+r} {y} H{x+w-r} A{r} {r} 0 0 1 {x+w} {y+r} V{y+h-r} A{r} {r} 0 0 1 {x+w-r} {y+h} "
            f"H{x+r} A{r} {r} 0 0 1 {x} {y+h-r} V{y+r} A{r} {r} 0 0 1 {x+r} {y} Z")


def circle(cx, cy, r):
    return f"M{cx-r} {cy} A{r} {r} 0 1 0 {cx+r} {cy} A{r} {r} 0 1 0 {cx-r} {cy} Z"


# --- A · Last one standing -------------------------------------------------
# A portrait photo (84 x 112, r 14) with a 45° mountain and a sun cut out.
# Its identical twin has been knocked flat: rotated 90° clockwise about its
# bottom-right corner, then set 16 units away on the same baseline.
def hills(x, y):
    """Two overlapping hills (circle caps above a baseline) as one outline."""
    base = 98
    c1, r1 = (32, 96), 20
    c2, r2 = (57, 98), 15
    def foot(c, r, sign):
        return c[0] + sign * math.sqrt(r * r - (c[1] - base) ** 2)
    # upper intersection of the two circles
    dx, dy = c2[0] - c1[0], c2[1] - c1[1]
    d = math.hypot(dx, dy)
    a = (r1 * r1 - r2 * r2 + d * d) / (2 * d)
    h = math.sqrt(r1 * r1 - a * a)
    mx, my = c1[0] + a * dx / d, c1[1] + a * dy / d
    px, py = mx + h * dy / d, my - h * dx / d
    if py > my - h * abs(dx) / d:  # pick the upper point
        px, py = mx - h * dy / d, my + h * dx / d
    return (f"M{x+foot(c1, r1, -1):.1f} {y+base} A{r1} {r1} 0 0 1 {x+px:.1f} {y+py:.1f} "
            f"A{r2} {r2} 0 0 1 {x+foot(c2, r2, 1):.1f} {y+base} Z")


def photo(x, y):
    w, h = 84, 112
    return (rrect(x, y, w, h, 14) + " "
            + hills(x, y) + " "  # two rolling hills
            + circle(x + 60, y + 32, 11))                          # sun


def concept_a_symbol():
    stand = photo(22, 74)                       # occupies x 22..106, y 74..186
    # fallen twin: rotate(90) about its own bottom-right corner, then shift right
    fallen = f'<path fill="{INK}" fill-rule="evenodd" transform="translate(150 102) rotate(90) translate(0 -84)" d="{photo(0, 0)}"/>'
    return f'<path fill="{INK}" fill-rule="evenodd" d="{stand}"/>\n{fallen}'


# --- B · Twin eyes ---------------------------------------------------------
# A square tile with two identical eyes; the right one is knocked out into a
# game-over ×.  The kept eye is a solid disc, the KO'd one a cross.
def cross(cx, cy, a, t, ccw=True):
    """A plus sign of arm reach a and half-thickness t, turned 45° into an ×."""
    pts = [(t, a), (-t, a), (-t, t), (-a, t), (-a, -t), (-t, -t), (-t, -a), (t, -a), (t, -t), (a, -t), (a, t), (t, t)]
    c = math.sqrt(0.5)
    pts = [((x - y) * c + cx, (x + y) * c + cy) for x, y in pts]
    if not ccw:
        pts.reverse()
    return "M" + " L".join(f"{x:.1f} {y:.1f}" for x, y in pts) + " Z"


def concept_b_symbol():
    tile = rrect(24, 24, 208, 208, 56)
    eye = circle(90, 122, 27)
    x = cross(166, 122, 33, 12)
    return f'<path fill="{INK}" fill-rule="evenodd" d="{tile} {eye} {x}"/>'


# --- Wordmark (monoline, stroke 24, round caps) -----------------------------
# Baseline 184, x-height 104, cap height 48.  Exploration only: strokes, to be
# outlined when a direction is chosen.
def wordmark(x0, ko_knocked=False):
    s = 'fill="none" stroke="{}" stroke-width="24" stroke-linecap="round" stroke-linejoin="round"'.format(INK)
    x = x0
    parts = []
    # T
    parts.append(f'<path {s} d="M{x} 48 H{x+80} M{x+40} 48 V184"/>'); x += 112
    # w (two 70° V's)
    parts.append(f'<path {s} d="M{x} 104 L{x+22} 184 L{x+44} 120 L{x+66} 184 L{x+88} 104"/>'); x += 120
    # i
    parts.append(f'<path {s} d="M{x} 104 V184"/><circle cx="{x}" cy="64" r="15" fill="{INK}"/>'); x += 32
    # n
    parts.append(f'<path {s} d="M{x} 184 V104 M{x} 140 A36 36 0 0 1 {x+72} 140 V184"/>'); x += 112
    # K
    parts.append(f'<path {s} d="M{x} 48 V184 M{x+76} 48 L{x+8} 120 M{x+30} 100 L{x+80} 184"/>'); x += 112
    # O: a rounded-square ring so a tilt is visible
    if ko_knocked:
        parts.append(f'<rect {s} x="{x}" y="60" width="112" height="112" rx="44" transform="translate(14 -10) rotate(24 {x+56} 116)"/>')
    else:
        parts.append(f'<rect {s} x="{x}" y="60" width="112" height="112" rx="44"/>')
    x += 112
    return "\n".join(parts), x


def lockup(symbol_body, name, title, knocked=False):
    wm, end = wordmark(320, knocked)
    w = end + 40
    return svg(w, 256, title, f'<g id="symbol">{symbol_body}</g>\n<g id="wordmark">{wm}</g>')


def concept_c():
    wm, end = wordmark(24, ko_knocked=True)
    return svg(end + 72, 256, "TwinKO wordmark, knocked O", f'<g id="wordmark">{wm}</g>')


def concept_c_symbol():
    # KO monogram: K upright, its twin-weight O rocked over 24° by the kick
    s = f'fill="none" stroke="{INK}" stroke-width="28" stroke-linecap="round" stroke-linejoin="round"'
    return svg(256, 256, "TwinKO KO monogram",
               f'<path {s} d="M40 64 V192 M108 64 L48 128 M74 104 L116 192"/>'
               f'<rect {s} x="132" y="80" width="88" height="88" rx="34" transform="translate(4 8) rotate(24 176 124)"/>')


(OUT / "a-symbol.svg").write_text(svg(256, 256, "TwinKO: last one standing", concept_a_symbol()))
(OUT / "a-lockup.svg").write_text(lockup(concept_a_symbol(), "TwinKO", "TwinKO lockup A"))
(OUT / "b-symbol.svg").write_text(svg(256, 256, "TwinKO: twin eyes", concept_b_symbol()))
(OUT / "b-lockup.svg").write_text(lockup(concept_b_symbol(), "TwinKO", "TwinKO lockup B"))
(OUT / "c-symbol.svg").write_text(concept_c_symbol())
(OUT / "c-lockup.svg").write_text(concept_c())
print("ok")


# --- Round 2 alternatives (B stays the chosen mark) -------------------------

def concept_d_symbol():
    """Viewfinder KO: B's twin eyes framed by four camera-viewfinder corners."""
    s = f'fill="none" stroke="{INK}" stroke-width="22" stroke-linecap="round" stroke-linejoin="round"'
    i, a = 36, 52  # corner inset and arm length
    corners = (f"M{i} {i+a} V{i} H{i+a} M{256-i-a} {i} H{256-i} V{i+a} "
               f"M{256-i} {256-i-a} V{256-i} H{256-i-a} M{i+a} {256-i} H{i} V{256-i-a}")
    return (f'<path {s} d="{corners}"/>'
            f'<path fill="{INK}" d="{circle(98, 128, 24)} {cross(160, 128, 30, 11)}"/>')


def concept_e_symbol():
    """Falling twin: two identical tiles; the kept one stands (dot), its twin
    tips over mid-fall (x)."""
    w, h, r = 64, 88, 14
    stand = rrect(36, 100, w, h, r) + " " + circle(68, 132, 11)
    twin = rrect(0, 0, w, h, r) + " " + cross(32, 32, 13, 5.5)
    return (f'<path fill="{INK}" fill-rule="evenodd" d="{stand}"/>'
            f'<path fill="{INK}" fill-rule="evenodd" transform="translate(196 188) rotate(30) translate({-w} {-h})" d="{twin}"/>')


def concept_f_symbol():
    """Pixel KO: B rebuilt on a 9x9 arcade pixel grid."""
    c, o = 24, 20
    holes = {(3, 2), (4, 1), (4, 2), (4, 3), (5, 2),          # round pixel eye
             (3, 5), (3, 7), (4, 6), (5, 5), (5, 7)}          # x
    corners = {(0, 0), (0, 8), (8, 0), (8, 8)}
    rects = "".join(f'<rect x="{o + col*c}" y="{o + row*c}" width="{c}" height="{c}"/>'
                    for row in range(9) for col in range(9)
                    if (row, col) not in holes | corners)
    return f'<g fill="{INK}" shape-rendering="crispEdges">{rects}</g>'


for name, body, title in [("d", concept_d_symbol(), "TwinKO viewfinder"),
                          ("e", concept_e_symbol(), "TwinKO falling twin"),
                          ("f", concept_f_symbol(), "TwinKO pixel")]:
    (OUT / f"{name}-symbol.svg").write_text(svg(256, 256, title, body))
    (OUT / f"{name}-lockup.svg").write_text(lockup(body, "TwinKO", title + " lockup"))
print("round 2 ok")
