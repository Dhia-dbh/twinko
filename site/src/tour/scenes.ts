/// What the device shows at each step of the tour: TwinKO's own screens,
/// played by a clock. `update(t)` puts a scene at `t` in [0, 1].
import { fit, place } from '../core/fit';
import { h } from '../dom';
import { icon } from '../icons';
import { ease, easeIn, easeOut, seg } from '../ko';
import { mark } from '../marks';

const urls = import.meta.glob<string>('../assets/tour/*.webp', { eager: true, query: '?url', import: 'default' });
const src = (name: string) => urls[`../assets/tour/${name}.webp`]!;

export interface Scene {
  el: HTMLElement;
  /** Logical size; the stage scales it to the device. */
  w: number;
  h: number;
  seconds: number;
  /** The moment to hold when not playing. */
  rest: number;
  /** Played once and left as it ends, rather than looped. */
  once?: boolean;
  /** Drawn straight on the stage, in whatever box it is given. */
  fill?: boolean;
  /** Without a phone's frame: it draws its own. */
  bare?: boolean;
  resize?(w: number, h: number): void;
  update(t: number): void;
}

type Point = [number, number];
type State = 'none' | 'kept' | 'ring' | 'bin';

const shot = (name: string, eager = false) =>
  h('img.shot', { src: src(name), alt: '', decoding: 'async', draggable: 'false', loading: eager ? 'eager' : 'lazy' });

const setText = (el: Element, s: string) => {
  if (el.textContent !== s) el.textContent = s;
};

/** Where a finger is along timed keys, easing between them. */
function along(t: number, keys: [number, Point][]): Point {
  if (t <= keys[0]![0]) return keys[0]![1];
  for (let i = 1; i < keys.length; i++) {
    const [b, to] = keys[i]!;
    if (t > b) continue;
    const [a, from] = keys[i - 1]!;
    const u = ease(seg(t, a, b));
    return [from[0] + (to[0] - from[0]) * u, from[1] + (to[1] - from[1]) * u];
  }
  return keys.at(-1)![1];
}

class Finger {
  readonly ripple = h('i');
  readonly el = h('div.finger', null, this.ripple);
  /** Moves along `keys`, pressing at each time in `taps`; gone after `until`. */
  update(t: number, keys: [number, Point][], taps: number[], until: number, held?: [number, number]) {
    const [x, y] = along(t, keys);
    const tap = taps.map((at) => (t - at) / 0.06).find((u) => u >= 0 && u <= 1);
    const wave = taps.map((at) => (t - at) / 0.12).filter((u) => u >= 0 && u <= 1).at(-1);
    const down = held && t > held[0] && t < held[1] ? 1 : tap == null ? 0 : Math.sin(tap * Math.PI);
    this.el.style.transform = `translate(${x}px, ${y}px) scale(${1 - 0.18 * down})`;
    this.el.style.opacity = String(seg(t, 0, 0.04) * (1 - seg(t, until, until + 0.06)));
    this.ripple.style.opacity = wave == null ? '0' : String(0.8 * (1 - wave));
    this.ripple.style.transform = `scale(${1 + 1.6 * (wave ?? 0)})`;
  }
}

/** The middle of an element inside a scene, measured afresh on each loop. */
function spot(el: HTMLElement, root: () => HTMLElement) {
  let last = 2;
  let at: Point = OFF;
  return (t: number): Point => {
    if (t < last && el.offsetWidth) {
      let [x, y] = [el.offsetWidth / 2, el.offsetHeight / 2];
      for (let n: HTMLElement | null = el; n && n !== root(); n = n.offsetParent as HTMLElement | null) {
        x += n.offsetLeft;
        y += n.offsetTop;
      }
      at = [x, y];
    }
    last = t;
    return at;
  };
}

/** The review screen, with room for groups of tiles to slide through. */
class Review {
  readonly count = h('b');
  readonly free = h('small');
  readonly undo = h('span.icon-btn', null, icon('undo'));
  readonly one = h('span', null, icon('touch', 18), 'Keep one');
  readonly several = h('span', null, icon('doneAll', 18), 'Keep several');
  readonly when = h('span');
  readonly hint = h('small');
  readonly keep = h('span.btn.fill');
  readonly tiles = h('div.tiles');
  readonly el: HTMLElement;

  constructor(top: HTMLElement) {
    this.el = h(
      'div.app.mock',
      null,
      top,
      h('div.app-bar', null, h('span.counter', null, icon('grid', 22), h('span', null, this.count, this.free)), h('span.grow'), this.undo),
      h('div.segmented', null, this.one, this.several),
      h('div.when', null, this.when, this.hint),
      this.tiles,
      h('div.keep-bar', null, h('span.btn.delete', null, icon('trash', 20), 'Delete all'), this.keep),
    );
  }

  set(count: string, free: string, keepOne: boolean, keep: string, when: string, hint = 'Double-tap a photo to see it full screen') {
    setText(this.count, count);
    setText(this.free, free);
    this.one.classList.toggle('on', keepOne);
    this.several.classList.toggle('on', !keepOne);
    setText(this.keep, keep);
    setText(this.when, when);
    setText(this.hint, hint);
  }
}

/** A group's tiles inside a review screen's `area`. */
class Tiles {
  readonly tiles: HTMLElement[];
  private readonly badges: HTMLElement[];
  private states: State[] = [];
  readonly el: HTMLElement;
  rects: { x: number; y: number; w: number; h: number }[] = [];

  constructor(names: string[], private readonly aspect: number, keys = false) {
    this.badges = names.map(() => h('span.badge'));
    this.tiles = names.map((n, i) => h('div.tile', null, shot(n), this.badges[i]!, keys && h('span.pill.key', null, String(i + 1))));
    this.el = h('div.group', null, ...this.tiles);
  }

  layout(w: number, hh: number) {
    const f = fit(this.tiles.length, this.aspect, w, hh);
    this.rects = place(this.tiles.length, f, w, hh).map((p) => ({ ...p, w: f.w, h: f.h }));
    this.tiles.forEach((el, i) => {
      const r = this.rects[i]!;
      Object.assign(el.style, { left: `${r.x}px`, top: `${r.y}px`, width: `${r.w}px`, height: `${r.h}px` });
    });
    return this;
  }

  centre(i: number, origin: Point): Point {
    const r = this.rects[i]!;
    return [origin[0] + r.x + r.w / 2, origin[1] + r.y + r.h / 2];
  }

  slide(dx: number) {
    this.el.style.transform = `translateX(${dx}px)`;
  }

  mark(...states: State[]) {
    states.forEach((s, i) => {
      if (this.states[i] === s) return;
      this.states[i] = s;
      this.tiles[i]!.classList.toggle('kept', s === 'kept');
      this.tiles[i]!.classList.toggle('dropped', s === 'ring' || s === 'bin');
      const b = this.badges[i]!;
      b.className = `badge ${{ none: '', kept: 'check', ring: 'ring', bin: 'bin' }[s]}`;
      b.replaceChildren(...(s === 'kept' ? [icon('check', 22)] : s === 'bin' ? [icon('trash', 18)] : []));
    });
  }
}

const PHONE = { w: 360, h: 734 };
/** The tiles' box on the phone's review screen. */
const AREA = { x: 16, y: 204, w: 328, h: 434 };
const ORIGIN: Point = [AREA.x, AREA.y];
const OFF: Point = [300, 790];

const statusBar = (dark = false) => h(`div.status${dark ? '.dark' : ''}`, null, '9:41', h('i'));

// ---------------------------------------------------------------------------

/** 0 · Three takes of one moment: the best is kept, the twins go. */
export function sheet(): Scene {
  const NAMES = ['friends-1', 'friends-3', 'friends-4'];
  const KEEP = 1;
  const frames = NAMES.map((n, i) => {
    const m = mark(i === KEEP, i, 4 / 3);
    return { m, el: h('div.take', null, shot(n, true), m.el) };
  });
  const el = h('div.takes', null, ...frames.map((f) => f.el));
  let at: Point[] = [];
  let grown = 1;
  const scene: Scene = {
    el,
    w: 0,
    h: 0,
    fill: true,
    seconds: 8,
    rest: 0.7,
    once: true,
    resize(w, hh) {
      const row = w > hh;
      const gap = row ? w * 0.02 : 14;
      const fw = row ? Math.min((w * 0.92 - gap * 2) / 3, (hh - 56) * (4 / 3)) : Math.min(w - 48, ((hh - 40 - gap * 2) / 3) * (4 / 3));
      const fh = fw * 0.75;
      const step = row ? fw + gap : fh + gap;
      at = NAMES.map((_, i) => (row ? [w / 2 - fw / 2 + (i - KEEP) * step, (hh - fh) / 2] : [(w - fw) / 2, hh / 2 - fh / 2 + (i - KEEP) * step]));
      grown = Math.min((w - 40) / fw, (hh - 44) / fh, 1.5);
      for (const f of frames) Object.assign(f.el.style, { width: `${fw}px`, height: `${fh}px` });
    },
    update(t) {
      frames.forEach(({ m, el }, i) => {
        const kept = i === KEEP;
        const come = easeOut(seg(t, i * 0.1, 0.09 + i * 0.1));
        const cross = kept ? 0 : 0.52 + (i ? 0.08 : 0);
        m.draw(kept ? seg(t, 0.35, 0.45) : seg(t, cross, cross + 0.06));
        const go = kept ? 0 : easeIn(seg(t, 0.75 + i * 0.02, 0.85 + i * 0.02));
        const grow = kept ? 1 + (grown - 1) * ease(seg(t, 0.82, 0.96)) : 1;
        const [x, y] = at[i]!;
        el.style.transform = `translate(${x}px, ${y + 26 * (1 - come) + 90 * go}px) rotate(${go * (i ? 7 : -7)}deg) scale(${grow * (1 - 0.15 * go)})`;
        el.style.opacity = String(come * (1 - go));
      });
    },
  };
  return scene;
}

/** 1 · Find similar photos: lines are drawn round neighbours that look alike,
 *  and the odd photo that strayed flies back to its twins. */
export function scan(): Scene {
  const chip = (name: string, n: string, on = false) => h(`span.chip${on ? '.on' : ''}`, null, name, h('b', null, n));
  const find = h('span.btn.fill', null, 'Find similar photos');
  const home = h(
    'div.app.mock.home',
    null,
    statusBar(),
    h('div.home-bar', null, markSvg(28), 'TwinKO', h('span.grow'), icon('settings')),
    h('div.chips', null, chip('All photos', '287'), chip('Camera', '249', true), chip('Trips', '37')),
    h(
      'div.card',
      null,
      h('b', null, 'Keep the best shot'),
      h('p', null, 'TwinKO finds photos of the same moment, including copies in backups. You choose what stays, and nothing leaves this device.'),
      h('p.src', null, icon('library', 22), 'Camera'),
      find,
    ),
  );

  // A camera roll, newest first: retakes sit next to each other. Two photos
  // stray, copies that came back later through a chat.
  const ROLL = [
    'selfie-1', 'selfie-2', 'selfie-3', 'duo-1',
    'friends-1', 'friends-2', 'friends-3', 'friends-4',
    'campfire-1', 'duo-1', 'duo-2', 'stars-1',
    'couple-1', 'couple-2', 'couple-3', 'dog-3',
    'moon-1', 'dog-1', 'dog-2', 'jump-1',
    'jump-2', 'jump-3', 'mountain-1', 'mountain-2',
  ]; // prettier-ignore
  const RUNS: [number, number][] = [[0, 2], [4, 7], [9, 10], [12, 14], [17, 18], [19, 21], [22, 23]];
  // Each stray flies to the slot in front of its twins; the photo that was
  // there, a one-off, takes the place it leaves.
  const STRAYS = [
    { from: 3, to: 8, run: 2, at: 0.64 },
    { from: 15, to: 16, run: 4, at: 0.76 },
  ];
  const FLY = 0.09;
  const S = 70;
  const PX = S + 15;
  const PY = S + 21;
  const col = (i: number) => 17.5 + (i % 4) * PX;
  const row = (i: number) => 150 + Math.floor(i / 4) * PY;
  const items = ROLL.map((name, i) => {
    const el = h('div.thumb', null, shot(name));
    Object.assign(el.style, { left: `${col(i)}px`, top: `${row(i)}px` });
    return { el, alone: !STRAYS.some((x) => x.from === i) && !RUNS.some(([a, b]) => i >= a && i <= b) };
  });
  const lines = outlines();
  const box = (x1: number, x2: number, y1: number, y2: number, r = 12) =>
    `M${x1 + r} ${y1}H${x2 - r}Q${x2} ${y1} ${x2} ${y1 + r}V${y2 - r}Q${x2} ${y2} ${x2 - r} ${y2}H${x1 + r}Q${x1} ${y2} ${x1} ${y2 - r}V${y1 + r}Q${x1} ${y1} ${x1 + r} ${y1}`;
  /** Outlines photos `a` to `b`, left open where they run on to the next row. */
  const around = (a: number, b: number, from: number) => {
    const drawn: SVGPathElement[] = [];
    for (let i = a; i <= b; ) {
      const end = Math.min(b, i - (i % 4) + 3);
      const [x1, x2, y1, y2] = [col(i) - 5, col(end) + S + 5, row(i) - 5, row(i) + S + 5];
      const r = 12;
      const d =
        end < b
          ? `M${x2 + 14} ${y1}H${x1 + r}Q${x1} ${y1} ${x1} ${y1 + r}V${y2 - r}Q${x1} ${y2} ${x1 + r} ${y2}H${x2 + 14}`
          : i > a
            ? `M${x1 - 14} ${y1}H${x2 - r}Q${x2} ${y1} ${x2} ${y1 + r}V${y2 - r}Q${x2} ${y2} ${x2 - r} ${y2}H${x1 - 14}`
            : box(x1, x2, y1, y2);
      drawn.push(lines.add(d, i > a ? from + 0.02 : from, i > a || end < b ? 0.03 : 0.04));
      i = end + 1;
    }
    return drawn[0]!;
  };
  /** When the scan has passed photo `i`. */
  const passed = (i: number) => 0.24 + (0.36 * (i + 1)) / ROLL.length;
  const outlined = RUNS.map(([a, b]) => around(a, b, passed(b)));
  const title = h('b');
  const figure = h('small.mono');
  const bar = h('i');
  const gallery = h(
    'div.app.mock.gallery',
    null,
    statusBar(),
    h('div.scan-head', null, title, figure, h('div.track', null, bar)),
    ...items.map((i) => i.el),
    lines.el,
  );
  const finger = new Finger();
  const el: HTMLElement = h('div', null, home, gallery, finger.el);
  const button = spot(find, () => el);
  return {
    el,
    ...PHONE,
    seconds: 10,
    rest: 0.92,
    update(t) {
      const open = easeOut(seg(t, 0.16, 0.22));
      gallery.style.opacity = String(open * (1 - seg(t, 0.97, 1)));
      find.style.transform = `scale(${t > 0.12 && t < 0.15 ? 0.97 : 1})`;
      const read = seg(t, 0.24, 0.6);
      const found = RUNS.filter(([, b]) => t >= passed(b) + 0.02).length;
      setText(title, found ? `${found} group${found > 1 ? 's' : ''} of twins` : 'Looking for twins');
      setText(figure, `${Math.round(249 * read)} of 249`);
      bar.style.transform = `scaleX(${read})`;
      items.forEach((it, i) => {
        const lit = seg(read * ROLL.length, i, i + 1);
        it.el.style.opacity = String((0.35 + 0.65 * lit) * (it.alone ? 1 - 0.55 * seg(t, 0.6, 0.64) : 1));
      });
      STRAYS.forEach(({ from, to, run, at }) => {
        // It lifts, flies over in an arc, and is set down among its twins.
        const lift = seg(t, at - 0.025, at) * (1 - seg(t, at + FLY - 0.01, at + FLY + 0.015));
        const u = ease(seg(t, at, at + FLY));
        const [dx, dy] = [col(to) - col(from), row(to) - row(from)];
        const a = items[from]!.el;
        a.style.zIndex = lift > 0 ? '3' : '';
        a.style.boxShadow = lift > 0 ? `0 ${10 * lift}px ${22 * lift}px rgb(0 0 0 / ${0.45 * lift})` : '';
        a.style.transform = `translate(${dx * u}px, ${dy * u - 26 * Math.sin(u * Math.PI)}px) scale(${1 + 0.24 * lift})`;
        const v = ease(seg(t, at + 0.02, at + FLY));
        items[to]!.el.style.transform = `translate(${-dx * v}px, ${-dy * v}px)`;
        // The rectangle opens to take it in.
        const [first, last] = RUNS[run]!;
        const w = ease(seg(t, at + FLY * 0.45, at + FLY));
        outlined[run]!.setAttribute('d', box(col(first) - 5 - PX * w, col(last) + S + 5, row(first) - 5, row(first) + S + 5));
      });
      lines.draw(t);
      const on = button(t);
      finger.update(t, [[0, OFF], [0.1, on], [0.16, on], [0.24, OFF]], [0.12], 0.17);
    },
  };
}

/** 2 · A tap keeps one and moves on; Keep several is there for close calls. */
export function keepOne(): Scene {
  const r = new Review(statusBar());
  const one = new Tiles(['selfie-1', 'selfie-2', 'selfie-3'], 3 / 4).layout(AREA.w, AREA.h);
  const many = new Tiles(['friends-1', 'friends-2', 'friends-3', 'friends-4'], 4 / 3).layout(AREA.w, AREA.h);
  const last = new Tiles(['couple-1', 'couple-2', 'couple-3'], 3 / 4).layout(AREA.w, AREA.h);
  r.tiles.append(one.el, many.el, last.el);
  const finger = new Finger();
  const el: HTMLElement = h('div', null, r.el, finger.el);
  const several = spot(r.several, () => el);
  const button = spot(r.keep, () => el);
  // Keep one; switch; pick two; keep them.
  const [T1, SWITCH, A, B, T2] = [0.13, 0.37, 0.49, 0.6, 0.74];
  const come = (t: number, at: number) => 380 * (1 - easeOut(seg(t, at + 0.07, at + 0.15)));
  const go = (t: number, at: number) => -380 * easeIn(seg(t, at + 0.05, at + 0.11));
  return {
    el,
    ...PHONE,
    seconds: 9,
    rest: 0.66,
    update(t) {
      const picked = t > T1 + 0.015;
      one.mark(...one.tiles.map((_, i): State => (!picked ? 'none' : i === 1 ? 'kept' : 'bin')));
      one.slide(go(t, T1));
      const mode = t > SWITCH + 0.01;
      const kept = [t > B + 0.015 && 1, t > A + 0.015 && 2].filter((x) => x !== false);
      many.mark(...many.tiles.map((_, i): State => (!mode ? 'none' : kept.includes(i) ? 'kept' : 'ring')));
      many.slide(t < T2 ? come(t, T1) : go(t, T2));
      last.mark('ring', 'ring', 'ring');
      last.slide(come(t, T2));
      const n = t > T2 + 0.08 ? 2 : t > T1 + 0.08 ? 1 : 0;
      r.set(
        `${n + 1} of 35`,
        ['', '11.4 MB to free', '18.9 MB to free'][n]!,
        !mode,
        !mode ? `Keep all ${n ? 4 : 3}` : n === 1 && kept.length ? `Keep ${kept.length} of 4` : 'Tap photos to keep',
        ['Mon 12 Oct 2026 · 10:21 · Lagoa, Portugal', 'Sun 4 Oct 2026 · 16:48 · Alès, France', 'Sat 12 Sep 2026 · 18:32 · Cascais, Portugal'][n]!,
      );
      const [first, sw, a, b, ok] = [one.centre(1, ORIGIN), several(t), many.centre(2, ORIGIN), many.centre(1, ORIGIN), button(t)];
      finger.update(
        t,
        [[0, OFF], [0.1, first], [0.2, first], [0.34, sw], [0.4, sw], [0.46, a], [0.52, a], [0.57, b], [0.63, b], [0.71, ok], [0.77, ok], [0.86, OFF]],
        [T1, SWITCH, A, B, T2],
        0.79,
      );
    },
  };
}

/** 3 · Double-tap for full screen, swipe to a better one, tap to keep it. */
export function compare(): Scene {
  const NAMES = ['jump-1', 'jump-2', 'jump-3'];
  const r = new Review(statusBar());
  const g = new Tiles(NAMES, 4 / 3).layout(AREA.w, AREA.h);
  r.tiles.append(g.el);
  const title = h('b');
  const slides = NAMES.map((n) => h('div.slide', null, shot(n), h('span.tap', null, 'Tap to keep'), h('span.badge.on', null, icon('check', 22))));
  const thumbs = NAMES.map((n) => h('div', null, shot(n)));
  const viewer = h(
    'div.mock.viewer-mock.on-film',
    null,
    statusBar(true),
    h('div.v-bar', null, icon('back'), h('span', null, title, h('small', null, 'Tap the photo to keep it and move on'))),
    ...slides,
    h('div.v-strip', null, ...thumbs),
    h('div.keep-bar', null, h('span.v-meta', null, h('b', null, '20:41 · Camera'), h('small', null, '4000×3000 · 3.8 MB')), h('span.btn.fill', null, 'Keep all 3')),
  );
  const finger = new Finger();
  const mid: Point = [180, 350];
  return {
    el: h('div', null, r.el, viewer, finger.el),
    ...PHONE,
    seconds: 7,
    rest: 0.76,
    update(t) {
      const open = easeOut(seg(t, 0.23, 0.33)) * (1 - easeIn(seg(t, 0.93, 0.98)));
      const page = easeOut(seg(t, 0.44, 0.56));
      const kept = t > 0.71;
      g.mark('none', 'none', 'none');
      r.set('4 of 35', '26.2 MB to free', true, 'Keep all 3', 'Sat 15 Aug 2026 · 20:41');
      viewer.style.opacity = String(open);
      viewer.style.transform = `scale(${0.94 + 0.06 * open})`;
      const at = Math.round(page);
      setText(title, `${at + 1} of 3`);
      slides.forEach((s, i) => {
        s.style.transform = `translateX(${(i - page) * 372}px)`;
        s.classList.toggle('kept', i === 1 && kept);
      });
      thumbs.forEach((s, i) => s.classList.toggle('on', i === at));
      const c = g.centre(0, ORIGIN);
      finger.update(t, [[0, OFF], [0.13, c], [0.26, c], [0.41, [285, 360]], [0.44, [285, 360]], [0.54, [80, 360]], [0.66, mid], [0.76, mid], [0.9, OFF]], [0.15, 0.2, 0.7], 0.8, [0.43, 0.54]);
    },
  };
}

/** 4 · Everything goes to the trash together, and undo brings it back. */
export function trash(): Scene {
  const big = h('b.big');
  const DROP = ['selfie-1', 'friends-1', 'couple-1', 'dog-2', 'selfie-3', 'jump-1', 'friends-4', 'couple-3', 'duo-2', 'dog-3'];
  const falling = DROP.map((n) => {
    const m = mark(false, 0, 1);
    m.draw(1);
    return h('div.thumb', null, shot(n), m.el);
  });
  const undoBtn = h('span.btn.text', null, 'Undo last group');
  const bin = h('div.bin', null, icon('trash', 44));
  const done = h(
    'div.app.mock.done',
    null,
    statusBar(),
    h('div.app-bar', null, h('h3', null, 'Review done')),
    h('div.done-body', null, big, h('p.muted', null, '61 photos from 35 groups moved to the trash. Empty it to get the space back.')),
    h('div.fall', null, ...falling, bin),
    h('div.stack', null, h('span.btn.line', null, icon('grid', 20), 'All groups'), h('span.btn.fill', null, 'Done'), undoBtn),
  );
  const r = new Review(statusBar());
  const g = new Tiles(['dog-1', 'dog-2', 'dog-3'], 3 / 4).layout(AREA.w, AREA.h);
  r.tiles.append(g.el);
  const finger = new Finger();
  const el: HTMLElement = h('div', null, done, r.el, finger.el);
  const at = spot(undoBtn, () => el);
  return {
    el,
    ...PHONE,
    seconds: 7,
    rest: 0.5,
    update(t) {
      const fill = seg(t, 0.06, 0.48);
      setText(big, `${Math.round(214 * easeOut(fill))} MB`);
      falling.forEach((f, i) => {
        const u = seg(fill, i * 0.075, i * 0.075 + 0.32);
        const x0 = 20 + ((i * 67) % 250);
        const x = x0 + (142 - x0) * easeIn(u);
        const y = 4 + 166 * easeIn(u);
        f.style.transform = `translate(${x}px, ${y}px) rotate(${(i % 2 ? 1 : -1) * 14 * (1 - u)}deg) scale(${1 - 0.7 * easeIn(u)})`;
        f.style.opacity = String(seg(u, 0, 0.15) * (1 - seg(u, 0.9, 1)));
      });
      bin.style.transform = `scale(${1 + 0.08 * Math.max(0, Math.sin(fill * 34)) * (fill < 1 ? 1 : 0)})`;
      const back = easeOut(seg(t, 0.7, 0.8)) * (1 - seg(t, 0.97, 1));
      r.el.style.transform = `translateX(${-100 * (1 - back)}%)`;
      g.mark('kept', 'ring', 'ring');
      r.set('35 of 35', '205 MB freed', false, 'Keep 1 of 3', 'Sun 8 Feb 2026 · 11:14');
      const undo = at(t);
      finger.update(t, [[0, OFF], [0.45, OFF], [0.6, undo], [0.7, undo], [0.85, OFF]], [0.65], 0.72);
    },
  };
}

/** 5 · The desktop app on an old backup, driven from the keyboard. */
export function desktop(): Scene {
  const appIcon = (size: number) => h('img', { src: `${import.meta.env.BASE_URL}favicon.svg`, alt: '', width: size, height: size, draggable: 'false' });
  const r = new Review(h('div.titlebar', null, appIcon(20), h('span', null, 'TwinKO'), h('i'), h('i'), h('i')));
  const first = new Tiles(['mountain-1', 'mountain-2', 'mountain-3', 'mountain-4'], 3 / 4, true);
  const second = new Tiles(['orchard-1', 'orchard-2', 'orchard-3'], 3 / 4, true);
  r.tiles.append(first.el, second.el);
  r.el.classList.add('window');

  const pointer = h('div.pointer');
  pointer.innerHTML = '<svg viewBox="0 0 24 24" width="34" height="34"><path d="M4 2l15 12.2-6.9.7 4 7.3-3 1.6-3.9-7.4L4 21z" fill="#fff" stroke="#111" stroke-width="1.4" stroke-linejoin="round"/></svg>';
  const win = h('div.win', null, r.el, pointer);
  const screen = h('div.screen', null, shot('stars-1'), win, h('div.taskbar', null, h('span', null, appIcon(22)), h('b', null, '9:41')));
  const monitor = h('div.monitor', null, screen);
  const stand = h('div.stand', null, h('i'), h('i'));

  // A keyboard like any other. Only the keys TwinKO answers to are marked.
  const key = (size: number, ...inside: (Node | string)[]) => {
    const el = h('i', null, ...inside);
    el.style.flexGrow = String(size);
    return el;
  };
  const plain = (n: number) => Array.from({ length: n }, () => key(1));
  const [right, space, enter] = [key(1, icon('next', 18)), key(6.4), key(2.2, '↵')];
  const keyboard = h(
    'div.keyboard',
    null,
    h('div', null, ...plain(13), key(1.8), h('u'), ...plain(3)),
    h('div', null, key(1.5), ...plain(12), key(1.3), h('u'), ...plain(3)),
    h('div', null, key(1.8), ...plain(11), enter, h('u'), h('s'), h('s'), h('s')),
    h('div', null, key(2.3), ...plain(10), key(2.7), h('u'), h('s'), key(1), h('s')),
    h('div', null, key(1.4), key(1.2), key(1.3), space, key(1.3), key(1.2), key(2.4), h('u'), key(1, icon('prev', 18)), key(1), right),
  );
  const button = h('i');
  const mouse = h('div.mouse', null, button, h('b'));
  const el = h('div.desk', null, stand, monitor, keyboard, mouse);

  const target = spot(first.tiles[1]!, () => win);
  // Click one photo; then, from the keyboard: along, keep it too, done.
  const [CLICK, ALONG, KEEP, DONE] = [0.2, 0.37, 0.49, 0.64];
  let start: Point = [0, 0];
  const scene: Scene = {
    el,
    w: 960,
    h: 738,
    bare: true,
    seconds: 7.5,
    rest: 0.58,
    resize(w, hh) {
      scene.w = w;
      scene.h = hh;
      const small = w < 900;
      el.classList.toggle('small', small);
      const keys = Math.round(hh * 0.18);
      const foot = Math.round(hh * 0.07);
      const mh = hh - keys - foot - hh * 0.02;
      const mw = Math.min(w, mh * 1.62);
      const edge = small ? 9 : 13;
      Object.assign(monitor.style, { width: `${mw}px`, height: `${mh}px`, left: `${(w - mw) / 2}px`, borderWidth: `${edge}px` });
      Object.assign(stand.style, { top: `${mh}px`, height: `${foot}px` });
      const kw = w * (small ? 0.74 : 0.62);
      Object.assign(keyboard.style, { width: `${kw}px`, height: `${keys}px`, left: `${(w - kw) / 2 - w * 0.05}px` });
      Object.assign(mouse.style, { height: `${keys * 0.68}px`, width: `${keys * 0.43}px`, left: `${(w + kw) / 2 - w * 0.05 + w * 0.035}px`, bottom: `${keys * 0.14}px` });
      // The app at its own size, scaled into the screen.
      const bar = small ? 24 : 30;
      const [sw, sh] = [mw - edge * 2, mh - edge * 2 - bar];
      const vw = small ? 600 : 1000;
      const scale = (sw * 0.95) / vw;
      const vh = (sh * 0.95) / scale;
      Object.assign(win.style, { width: `${vw}px`, height: `${vh}px`, transform: `translate(${sw * 0.025}px, ${sh * 0.025}px) scale(${scale})` });
      const box = [vw - 32, vh - 24 - (small ? 36 + 60 + 80 : 36 + 60 + 42 + 60 + 88)] as const;
      first.layout(...box);
      second.layout(...box);
      start = [vw * 0.72, vh * 0.86];
    },
    update(t) {
      const kept = new Set<number>();
      if (t >= CLICK) kept.add(1);
      if (t >= KEEP) kept.add(2);
      const cursor = t >= ALONG ? 2 : t >= CLICK ? 1 : -1;
      first.tiles.forEach((el, i) => el.classList.toggle('cursor', i === cursor && t < DONE + 0.03));
      first.mark(...first.tiles.map((_, i): State => (kept.has(i) ? 'kept' : 'ring')));
      second.mark('ring', 'ring', 'ring');
      const go = seg(t, DONE + 0.02, DONE + 0.13);
      const span = win.clientWidth + 40;
      first.slide(-span * easeIn(go));
      second.slide(span * (1 - easeOut(go)));
      const next = go > 0.5;
      r.set(
        next ? '13 of 148' : '12 of 148',
        next ? '1.3 GB to free' : '1.2 GB to free',
        false,
        !next && kept.size ? `Keep ${kept.size} of 4` : 'Click photos to keep',
        next ? 'Old phone / Summer' : 'Old phone / WhatsApp',
        'No dates left in this backup: matched by looks alone',
      );
      const down = (at: number) => t >= at && t < at + 0.055;
      right.classList.toggle('down', down(ALONG));
      space.classList.toggle('down', down(KEEP));
      enter.classList.toggle('down', down(DONE));
      button.classList.toggle('down', down(CLICK));
      // The mouse on the desk makes the pointer's journey in small.
      const to = target(t);
      const [x, y] = along(t, [[0.04, start], [0.17, to], [0.88, to], [0.98, start]]);
      pointer.style.transform = `translate(${x}px, ${y}px) scale(${down(CLICK) ? 0.88 : 1})`;
      mouse.style.transform = `translate(${(x - start[0]) * 0.05}px, ${(y - start[1]) * 0.05}px)`;
    },
  };
  return scene;
}

/** 6 · Photos gather round Ko, waiting to be tried. */
export function invite(): Scene {
  // Centres and heights as shares of the stage, with the middle left to Ko.
  const WIDE: [string, number, number, number, number][] = [
    ['selfie-2', 0.13, 0.37, 0.31, -7],
    ['friends-3', 0.22, 0.8, 0.25, 5],
    ['dog-1', 0.86, 0.32, 0.31, 6],
    ['couple-2', 0.76, 0.75, 0.33, -5],
  ];
  const TALL: [string, number, number, number, number][] = [
    ['selfie-2', 0.2, 0.225, 0.17, -7],
    ['dog-1', 0.8, 0.225, 0.17, 6],
    ['couple-2', 0.19, 0.8, 0.19, 6],
    ['orchard-2', 0.81, 0.79, 0.19, -5],
  ];
  const cards = [...new Set([...WIDE, ...TALL].map(([n]) => n))].map((n) => ({ n, el: h('div.card-photo', null, shot(n)) }));
  let box = { w: 0, h: 0 };
  return {
    el: h('div.invite', null, ...cards.map((c) => c.el)),
    w: 0,
    h: 0,
    fill: true,
    seconds: 12,
    rest: 0.5,
    resize(w, hh) {
      box = { w, h: hh };
    },
    update(t) {
      const set = box.w > box.h ? WIDE : TALL;
      for (const { n, el } of cards) {
        const i = set.findIndex((c) => c[0] === n);
        el.hidden = i < 0;
        if (i < 0) continue;
        const [, cx, cy, share, tilt] = set[i]!;
        const u = easeOut(seg(t, 0.06 + i * 0.012, 0.13 + i * 0.012));
        const bob = Math.sin(t * Math.PI * 8 + i * 1.7) * 5;
        el.style.height = `${share * box.h}px`;
        const x = box.w * (0.5 + (cx - 0.5) * u);
        const y = box.h * (0.6 + (cy - 0.6) * u) + bob * u;
        el.style.transform = `translate(${x}px, ${y}px) translate(-50%, -50%) rotate(${tilt * u}deg) scale(${0.4 + 0.6 * u})`;
        el.style.opacity = String(seg(u, 0, 0.4));
      }
    },
  };
}

/** Lines that draw themselves over the phone's screen. */
function outlines() {
  const NS = 'http://www.w3.org/2000/svg';
  const el = document.createElementNS(NS, 'svg');
  el.setAttribute('class', 'outlines');
  el.setAttribute('viewBox', '0 0 360 734');
  const paths: { p: SVGPathElement; at: number; for: number }[] = [];
  return {
    el,
    add(d: string, at: number, length: number): SVGPathElement {
      const p = document.createElementNS(NS, 'path');
      p.setAttribute('d', d);
      p.setAttribute('pathLength', '1');
      el.append(p);
      paths.push({ p, at, for: length });
      return p;
    },
    draw(t: number) {
      for (const { p, at, for: length } of paths) {
        const u = ease(seg(t, at, at + length));
        p.style.strokeDashoffset = String(1 - u);
        p.style.visibility = u > 0 ? 'visible' : 'hidden';
      }
    },
  };
}

/** The TwinKO mark: Ko's face, cut out of a tile in the text colour. */
export function markSvg(size: number): SVGElement {
  const t = document.createElement('template');
  t.innerHTML = `<svg class="ko-mark" viewBox="24 24 208 208" width="${size}" height="${size}" aria-hidden="true"><rect x="24" y="24" width="208" height="208" rx="56" fill="currentColor"/><g fill="#e23b2e" fill-opacity=".34"><ellipse cx="66" cy="168" rx="17" ry="9"/><ellipse cx="190" cy="168" rx="17" ry="9"/></g><g fill="none" stroke="var(--face)" stroke-linecap="round"><path stroke-width="14" d="M68 130Q90 100 112 130"/><path stroke-width="22" d="M145 101L187 143M187 101L145 143"/><path stroke-width="10" d="M108 176Q128 198 148 176"/></g></svg>`;
  return t.content.firstElementChild as SVGElement;
}
