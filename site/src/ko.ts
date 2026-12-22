/// Ko, the TwinKO mark come to life: a port of app/lib/ui/companion.dart.
/// It breathes, blinks, looks around, talks, and wobbles when poked.
export type Mood = 'calm' | 'happy' | 'surprised' | 'asleep';

const INK = '#161616';
const PAPER = '#F4F1EA';
const { sin, cos, PI, exp, max, abs } = Math;

export const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');

export class Ko {
  readonly el = document.createElement('canvas');
  mood: Mood = 'calm';
  talking = false;
  /** Where it looks, each axis from -1 to 1. */
  look = { x: 0, y: 0 };

  private readonly g = this.el.getContext('2d')!;
  private eyes = { x: 0, y: 0 };
  private blinkAt = -10;
  private nextBlink = 1.2;
  private pokedAt = -10;
  private now = 0;
  private size = 0;

  constructor(private readonly rim = '#0F0F10') {
    this.el.className = 'ko';
    this.el.setAttribute('role', 'img');
    this.el.setAttribute('aria-label', 'Ko, your guide');
  }

  /** `zoom` is how much larger than `size` it will be shown at most. */
  resize(size: number, zoom = 1) {
    this.size = size;
    const px = Math.round(size * zoom * Math.min(devicePixelRatio, 3));
    if (this.el.width !== px) this.el.width = this.el.height = px;
    this.el.style.width = this.el.style.height = `${size}px`;
  }

  poke() {
    this.pokedAt = this.now;
  }

  /** Turns to a point on the screen. */
  lookAt(x: number, y: number) {
    const r = this.el.getBoundingClientRect();
    const dx = x - (r.left + r.width / 2);
    const dy = y - (r.top + r.height / 2);
    const d = Math.hypot(dx, dy) || 1;
    const k = Math.min(1, d / (this.size * 1.5)) / d;
    this.look = { x: dx * k, y: dy * k };
  }

  /** Draws it at time `t` in seconds. */
  draw(t: number) {
    const still = reducedMotion.matches;
    this.now = t;
    if (t >= this.nextBlink) {
      this.blinkAt = t;
      this.nextBlink = t + (Math.random() < 0.2 ? 0.28 : 2 + Math.random() * 3.5);
    }
    const lag = still ? 1 : 0.12;
    this.eyes.x += (this.look.x - this.eyes.x) * lag;
    this.eyes.y += (this.look.y - this.eyes.y) * lag;

    const { g, eyes: look, talking } = this;
    const giggling = t - this.pokedAt < 1.1;
    const mood = giggling ? 'happy' : this.mood;
    const asleep = mood === 'asleep';
    const breath = still ? 0 : asleep ? sin((t * 2 * PI) / 4.2) * 0.032 : sin((t * 2 * PI) / 2.6) * 0.018;
    const voice = talking && !still ? sin(t * 17) * 0.018 : 0;
    const j = Math.min(1, (t - this.pokedAt) / 0.75);
    const wobble = still || j >= 1 ? 0 : sin(j * PI * 5) * (1 - j) * 0.16;

    g.setTransform(1, 0, 0, 1, 0, 0);
    g.clearRect(0, 0, this.el.width, this.el.height);
    g.scale(this.el.width / 256, this.el.width / 256);
    // The body stands on y = 232 of the mark's 256 grid.
    g.translate(128, 232);
    g.rotate(look.x * 0.035);
    g.scale(1 - breath * 0.6 - voice * 0.6 + wobble, 1 + breath + voice - wobble);
    g.translate(-128, -232);

    g.beginPath();
    g.roundRect(14, 14, 228, 228, 66);
    g.fillStyle = this.rim;
    g.fill();
    g.beginPath();
    g.roundRect(24, 24, 208, 208, 56);
    g.fillStyle = PAPER;
    g.fill();

    g.translate(look.x * 9, look.y * 7);
    g.lineCap = 'round';
    g.strokeStyle = INK;
    g.fillStyle = INK;
    const dt = t - this.blinkAt;
    const shut = still || dt < 0 || dt > 0.16 ? 0 : sin((dt / 0.16) * PI);

    // The icon's face: blushing, and never without a mouth.
    g.fillStyle = 'rgba(226,59,46,.28)';
    this.oval(66, 168, 17, 9);
    this.oval(190, 168, 17, 9);
    g.fillStyle = INK;

    // The eye it keeps.
    if (asleep) {
      g.lineWidth = 16;
      this.curve(66, 120, 90, 146, 114, 120);
    } else if (mood === 'happy') {
      g.lineWidth = 16;
      this.curve(68, 130, 90, 100, 112, 130);
    } else {
      const r = mood === 'surprised' ? 31 : 27;
      this.oval(90, 122, r, max(3, r * (1 - shut * 0.92)));
      if (shut < 0.5) {
        g.fillStyle = PAPER;
        this.oval(81 + look.x * 5, 112 + look.y * 4, 6.5, 6.5);
        g.fillStyle = INK;
      }
    }

    // The twin it knocked out.
    g.save();
    g.translate(166, 122);
    g.rotate(still ? 0 : talking ? sin(t * 9) * 0.12 : sin(t * 0.9) * 0.04);
    const grow = mood === 'surprised' ? 1.12 : 1;
    g.scale(grow, asleep ? 0.62 : grow * (1 - shut * 0.7));
    g.lineWidth = 24;
    g.beginPath();
    g.moveTo(-21, -21);
    g.lineTo(21, 21);
    g.moveTo(21, -21);
    g.lineTo(-21, 21);
    g.stroke();
    g.restore();

    if (talking) {
      const open = still ? 0.5 : 0.3 + 0.7 * abs(sin(t * 11) * sin(t * 3.7 + 1));
      const w = 30 - open * 6;
      const h = 6 + 20 * open;
      g.beginPath();
      g.roundRect(128 - w / 2, 182 - h / 2, w, h, Math.min(14, h / 2, w / 2));
      g.fill();
    } else if (asleep) {
      const puff = still ? 0 : sin((t * 2 * PI) / 4.2);
      this.oval(128, 184, 8 + puff * 2.5, 7 + puff * 3);
    } else if (mood === 'surprised') {
      this.oval(128, 182, 9, 11);
    } else {
      g.lineWidth = 12;
      this.curve(108, 176, 128, 198, 148, 176);
    }
  }

  private oval(x: number, y: number, rx: number, ry: number) {
    this.g.beginPath();
    this.g.ellipse(x, y, rx, ry, 0, 0, 2 * PI);
    this.g.fill();
  }

  private curve(x0: number, y0: number, cx: number, cy: number, x1: number, y1: number) {
    this.g.beginPath();
    this.g.moveTo(x0, y0);
    this.g.quadraticCurveTo(cx, cy, x1, y1);
    this.g.stroke();
  }
}

export const seg = (t: number, a: number, b: number) => Math.min(1, Math.max(0, (t - a) / (b - a)));
export const ease = (u: number) => u * u * (3 - 2 * u);
export const easeOut = (u: number) => 1 - (1 - u) ** 3;
export const easeIn = (u: number) => u ** 3;

/** One hop: progress `u` in [0, 1] to where it is and how it is squashed. */
export function hop(u: number, height: number) {
  let sx = 1;
  let sy = 1;
  let lift = 0;
  if (u < 0.18) {
    const p = sin((seg(u, 0, 0.18) * PI) / 2);
    sx = 1 + 0.18 * p;
    sy = 1 - 0.22 * p;
  } else if (u < 0.82) {
    const q = seg(u, 0.18, 0.82);
    lift = sin(q * PI) * height;
    const speed = abs(2 * q - 1);
    sy = 1 + 0.16 * speed;
    sx = 1 - 0.11 * speed;
  } else if (u < 1) {
    const r = seg(u, 0.82, 1);
    const squash = exp(-4 * r) * cos(2.5 * PI * r) * (1 - r);
    sy = 1 - 0.24 * squash;
    sx = 1 + 0.2 * squash;
  }
  return { sx, sy, lift, along: ease(seg(u, 0.18, 0.82)) };
}
