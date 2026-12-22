/// The grease pencil: a loop round the photo kept, a cross on its twins.
/// Drawn to `p` in [0, 1], with the app's slightly lopsided hand
/// (app/lib/ui/contact_strip.dart).
const NS = 'http://www.w3.org/2000/svg';

function loop(seed: number, w: number): string {
  let d = '';
  for (let k = 0; k <= 64; k++) {
    const a = -1.9 + ((2 * Math.PI + 0.55) * k) / 64;
    const wobble = 1 + 0.025 * Math.sin(2 * a + seed) + (0.04 * k) / 64;
    d += `${k ? 'L' : 'M'}${(w / 2 + Math.cos(a) * w * 0.52 * wobble).toFixed(2)} ${(50 + Math.sin(a) * 52 * wobble).toFixed(2)}`;
  }
  return d;
}

export interface Mark {
  el: SVGSVGElement;
  draw(p: number): void;
}

/** `aspect` is the frame's width over its height. */
export function mark(kept: boolean, seed = 0, aspect = 3 / 4): Mark {
  const w = 100 * aspect;
  const el = document.createElementNS(NS, 'svg');
  el.setAttribute('class', 'mark');
  el.setAttribute('viewBox', `0 0 ${w} 100`);
  el.setAttribute('aria-hidden', 'true');
  const paths = (kept ? [loop(seed, w)] : [`M${w * 0.2} 30L${w * 0.82} 72`, `M${w * 0.8} 28L${w * 0.22} 70`]).map((d) => {
    const p = document.createElementNS(NS, 'path');
    p.setAttribute('d', d);
    p.setAttribute('pathLength', '1');
    el.append(p);
    return p;
  });
  const draw = (v: number) =>
    paths.forEach((p, i) => {
      const at = kept ? 1 - (1 - v) ** 3 : Math.min(1, Math.max(0, v * 2 - i));
      p.style.strokeDashoffset = String(1 - at);
      p.style.visibility = at > 0 ? 'visible' : 'hidden';
    });
  draw(0);
  return { el, draw };
}
