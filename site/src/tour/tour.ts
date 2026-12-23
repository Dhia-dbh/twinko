/// The tour is the page: Ko on a stage, one step per scroll. The next step
/// only exists once the current one is on screen, so it cannot be skipped,
/// and each step is a few short lines, so nobody needs to. It opens on Ko
/// asleep mid-screen. The tap that wakes it also lets the page make sound, so its
/// voice is heard from the first word. It says hello; once it has moved to its corner the
/// photos come one by one.
import { h } from '../dom';
import { icon, type IconName } from '../icons';
import { ease, hop, Ko, reducedMotion, seg } from '../ko';
import { Voice } from '../voice';
import { compare, desktop, invite, keepOne, scan, sheet, trash, type Scene } from './scenes';

interface Rect {
  x: number;
  y: number;
  w: number;
  h: number;
  r: number;
}
/** Where Ko stands: its feet, and its size against the usual one. */
interface Pose {
  x: number;
  y: number;
  k: number;
}
interface Layout {
  ko: Pose;
  /** Above Ko, or `beside` it: then `up` is how far off its feet it floats. */
  bubble: { x: number; w: number; beside?: number };
  device: Rect;
}

const HOP = 0.72;
const LINE_PAUSE = 0.22;
/** A longer breath, for a step whose scene needs it: the first one marks the
 *  photos before Ko says which to keep. */
const BREATH: Record<number, number> = { 0: 0.6 };
/** The opening: how long Ko's words stay mid-screen, then its way to the corner. */
const READ = 0.55;
const LEAP = 1.1;

/** Words the bubble draws rather than writes. */
const DRAWN: Record<string, IconName> = { Windows: 'windows', Linux: 'linux' };
const DRAWN_WORD = new RegExp(`(${Object.keys(DRAWN).join('|')})`);

/** `text` as it shows in the bubble. */
function written(text: string): Node[] {
  return text.split(DRAWN_WORD).filter(Boolean).map((t) => (DRAWN[t] ? icon(DRAWN[t]) : document.createTextNode(t)));
}

/** `n` letters into `line`; a drawn word comes all at once. */
function upTo(line: string, n: number): number {
  let at = 0;
  for (const t of line.split(DRAWN_WORD)) {
    if (DRAWN[t] && n > at && n < at + t.length) return at + t.length;
    at += t.length;
  }
  return Math.max(0, n);
}

export class Tour {
  private readonly root = document.querySelector<HTMLElement>('.tour')!;
  private readonly stage = this.root.querySelector<HTMLElement>('.stage')!;
  private readonly stops = [...this.root.querySelectorAll<HTMLElement>('.stop')];
  private readonly beyond = [...document.querySelectorAll<HTMLElement>('.beyond')];
  private readonly device = this.stage.querySelector<HTMLElement>('.device')!;
  private readonly bubble = this.stage.querySelector<HTMLElement>('.bubble')!;
  private readonly lines = this.bubble.querySelector<HTMLElement>('.lines')!;
  private readonly live = this.stage.querySelector<HTMLElement>('[role=status]')!;
  private readonly body = this.stage.querySelector<HTMLElement>('.ko-body')!;
  private readonly shadow = this.stage.querySelector<HTMLElement>('.ko-shadow')!;
  private readonly back = this.stage.querySelector<HTMLButtonElement>('.back')!;
  private readonly next = this.stage.querySelector<HTMLButtonElement>('.next')!;
  private readonly dots = [...this.stage.querySelectorAll<HTMLElement>('.dots i')];
  private readonly ko = new Ko();
  /** What Ko says at each step, line by line. */
  private readonly texts: string[][];
  /** What it adds aloud, without writing it. */
  private readonly asides: string[][];
  private readonly scenes: Scene[] = [sheet(), scan(), keepOne(), compare(), trash(), desktop(), invite()];
  private layouts: Layout[] = [];
  private centre!: Layout;
  private opening: 'asleep' | 'centre' | 'moving' | null = null;
  private readonly born = performance.now() / 1000;
  private wokeAt = 0;
  private waking = false;
  private readonly voice = new Voice();
  private readonly sound = this.stage.querySelector<HTMLButtonElement>('.sound')!;
  private wakeUp: HTMLElement | null = null;
  /** When each line on show starts, how long it takes, and whether it is due. */
  private plan: { line: string; at: number; for: number; due: boolean; shown: boolean }[] = [];

  private step = 0;
  private reached = 0;
  private size = 0;
  private pose: Pose = { x: 0, y: 0, k: 1 };
  private from: Pose = this.pose;
  private to: Pose = this.pose;
  private hopAt = -9;
  private hopFor = HOP;
  private hopHigh = 0;
  private shown = -1;
  private landed = true;
  private sayAt = 0;
  /** A tap on the bubble shows all of its words at once. */
  private skipped = false;
  private sceneAt = 0;
  private frame = 0;
  private pointer: { x: number; y: number; at: number } | null = null;
  private wheel = { last: 0, fired: 0, size: 0, armed: true };

  constructor() {
    const lines = (which: string) => this.stops.map((s) => [...s.querySelectorAll(which)].map((l) => l.textContent!));
    this.texts = lines('span:not([hidden])');
    this.asides = lines('span[hidden]');
    for (const s of this.scenes) {
      s.el.classList.add('scene');
      this.device.append(s.el);
    }
    this.body.append(this.ko.el);

    // Always from the top, on every load, unless a link leads past the tour.
    history.scrollRestoration = 'manual';
    const past = location.hash === '#try' || location.hash === '#get';
    if (!past) scrollTo({ top: 0, behavior: 'instant' });
    const seen = sessionStorage.getItem('toured') || past;
    this.reached = seen ? this.stops.length : 0;
    this.gate();
    document.documentElement.classList.add('touring');

    if (!past) this.sleep();
    this.layout();
    this.show(this.at(), true);
    addEventListener('resize', () => this.layout());
    addEventListener('scroll', () => this.scrolled(), { passive: true });
    addEventListener('wheel', (e) => this.wheeled(e), { passive: false });
    addEventListener('keydown', (e) => this.key(e));
    this.swipes();
    addEventListener('pointermove', (e) => {
      if (e.pointerType === 'mouse') this.pointer = { x: e.clientX, y: e.clientY, at: this.now };
    });
    this.next.onclick = () => this.go(this.step + 1);
    this.back.onclick = () => this.go(this.step - 1);
    this.bubble.onclick = () => {
      this.skipped = true;
      this.voice.hush();
    };
    this.sound.onclick = () => this.setSound(!this.voice.on);
    this.labelSound();
    let inView = false;
    const staged = () => this.voice.stage(inView && !document.hidden);
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) this.voice.hush();
      staged();
    });
    this.body.onclick = () => {
      if (this.opening === 'asleep') return void this.wake(true);
      this.ko.poke();
      if (this.now > this.hopAt + this.hopFor) this.travel(this.pose, 0.5);
    };
    this.device.onclick = () => this.landed && !this.opening && this.again();
    new IntersectionObserver(([e]) => {
      cancelAnimationFrame(this.frame);
      inView = e!.isIntersecting;
      staged();
      if (inView) this.frame = requestAnimationFrame(this.tick);
    }).observe(this.stage);
    document.fonts.ready.then(() => this.layout());
    if (location.hash && seen) document.querySelector(location.hash)?.scrollIntoView({ behavior: 'instant' });
  }

  private get now() {
    return performance.now() / 1000;
  }
  private get height() {
    return this.stops[0]!.offsetHeight;
  }
  /** The step the page is scrolled to; `stops.length` is past the tour. */
  private at() {
    return Math.min(this.stops.length, Math.max(0, Math.round(scrollY / this.height)));
  }

  // --- Waking -------------------------------------------------------------

  /** Ko sleeps until it is woken, with its voice or without. */
  private sleep() {
    this.opening = 'asleep';
    this.voice.load();
    this.body.append(h('div.zzz', { 'aria-hidden': 'true' }, h('i', null, 'z'), h('i', null, 'z'), h('i', null, 'z')));
    this.wakeUp = h(
      'div.wake.on-film',
      null,
      h('button.btn.call', { type: 'button', onclick: () => this.wake(true) }, icon('soundOn', 26), 'Wake Ko up'),
      h('button.btn.text', { type: 'button', onclick: () => this.wake(false) }, 'Continue without sound'),
    );
    this.stage.append(this.wakeUp);
  }

  private async wake(sound: boolean) {
    if (this.opening !== 'asleep' || this.waking) return;
    this.waking = true;
    this.wakeUp!.classList.add('gone');
    // Never kept waiting for a slow line: it can start to speak later on.
    if (sound) await Promise.race([this.voice.wake(this.texts[0]!).catch(() => {}), new Promise((r) => setTimeout(r, 2500))]);
    this.opening = 'centre';
    this.wokeAt = this.now;
    this.ko.poke();
    this.body.querySelector('.zzz')?.remove();
    this.write(0);
    this.arrange();
    this.labelSound();
    setTimeout(() => this.wakeUp?.remove(), 400);
  }

  private async setSound(on: boolean) {
    if (on) await this.voice.wake(this.script()).catch(() => {});
    else this.voice.off();
    this.labelSound();
    // Turned on, it says the step again.
    if (this.voice.on && this.landed && this.opening !== 'moving') {
      this.write(this.step);
      this.again();
    }
  }

  /** Says the step from its first word, with its scene from the start. */
  private again() {
    this.voice.hush();
    this.write(this.step);
    this.sceneAt = this.now;
    this.sayAt = this.now + 0.3;
  }

  private labelSound() {
    const on = this.voice.on;
    this.sound.replaceChildren(icon(on ? 'soundOn' : 'soundOff', 24));
    this.sound.setAttribute('aria-label', on ? 'Turn the sound off' : 'Turn the sound on');
  }

  // --- Moving -------------------------------------------------------------

  /** Shows the stops up to one past the furthest reached. */
  private gate() {
    this.stops.forEach((s, i) => (s.hidden = i > this.reached + 1));
    for (const b of this.beyond) b.hidden = this.reached < this.stops.length - 1;
  }

  go(to: number) {
    if (to < 0 || to > this.stops.length) return;
    if (to > this.reached + 1) return;
    if (this.opening === 'asleep') {
      // Scrolling cannot wake it: point at what does.
      if (to > 0) this.wakeUp?.animate([{ scale: 1 }, { scale: 1.07 }, { scale: 1 }], { duration: 320, easing: 'ease-in-out' });
      return;
    }
    if (this.opening && to > 0) return this.leaveCentre();
    if (this.stops[to]?.hidden || to === this.stops.length) {
      this.reached = Math.max(this.reached, to - 1);
      this.gate();
    }
    scrollTo({ top: to * this.height, behavior: reducedMotion.matches ? 'instant' : 'smooth' });
  }

  private settling = 0;
  private touching = false;
  private scrolled() {
    const at = this.at();
    const end = this.stops.length * this.height;
    document.documentElement.classList.toggle('touring', scrollY < end - 2);
    if (at !== this.step && at < this.stops.length) this.show(at);
    if (at === this.stops.length) {
      sessionStorage.setItem('toured', '1');
      this.voice.hush();
    }
    this.settle();
  }

  /** Never rests between two steps: goes to the nearer once scrolling stops. */
  private settle() {
    clearTimeout(this.settling);
    this.settling = window.setTimeout(() => {
      const at = this.at();
      if (!this.touching && scrollY < this.stops.length * this.height - 2 && Math.abs(scrollY - at * this.height) > 2) this.go(at);
    }, 180);
  }

  /** The stage is pinned, so a swipe has nothing to drag: it turns the step. */
  private swipes() {
    let from: { x: number; y: number } | null = null;
    this.stage.addEventListener('touchstart', (e) => (from = e.touches.length === 1 ? { x: e.touches[0]!.clientX, y: e.touches[0]!.clientY } : null), { passive: true });
    this.stage.addEventListener('touchend', (e) => {
      if (!from) return;
      const dx = e.changedTouches[0]!.clientX - from.x;
      const dy = e.changedTouches[0]!.clientY - from.y;
      from = null;
      const d = Math.abs(dy) >= Math.abs(dx) ? dy : dx;
      if (Math.abs(d) > 32) this.go(this.step - Math.sign(d));
    });
    addEventListener('touchstart', () => (this.touching = true), { passive: true });
    for (const end of ['touchend', 'touchcancel']) {
      addEventListener(end, () => {
        this.touching = false;
        this.settle();
      });
    }
  }

  /** One push of the wheel or trackpad, one step, whatever its momentum. */
  private wheeled(e: WheelEvent) {
    const end = this.stops.length * this.height;
    if (e.ctrlKey || scrollY > end + 1 || (scrollY > end - 1 && e.deltaY > 0)) return;
    e.preventDefault();
    const w = this.wheel;
    const now = e.timeStamp;
    const size = Math.abs(e.deltaY) * (e.deltaMode ? 30 : 1);
    if (now - w.last > 160) w.armed = true;
    else if (now - w.fired > 800 && size > w.size * 1.4) w.armed = true;
    else if (now - w.fired > 1300 && size >= 60) w.armed = true;
    w.last = now;
    w.size = size;
    if (!w.armed || size < 4) return;
    w.armed = false;
    w.fired = now;
    const from = scrollY > end - 1 ? this.stops.length : this.step;
    this.go(from + Math.sign(e.deltaY));
  }

  private key(e: KeyboardEvent) {
    if (scrollY >= this.stops.length * this.height - 2 || e.ctrlKey || e.metaKey || e.altKey) return;
    if (e.target instanceof HTMLButtonElement && (e.key === ' ' || e.key === 'Enter')) return;
    const by = { ArrowDown: 1, ArrowRight: 1, PageDown: 1, Enter: this.opening === 'asleep' ? 1 : 0, ' ': e.shiftKey ? -1 : 1, End: 1, ArrowUp: -1, ArrowLeft: -1, PageUp: -1 }[e.key];
    if (!by) return;
    e.preventDefault();
    if (this.opening === 'asleep') return void this.wake(true);
    this.go(this.step + by);
  }

  // --- Staging ------------------------------------------------------------

  private layout() {
    const W = this.stage.clientWidth;
    const H = this.stage.clientHeight;
    const wide = W >= 900 && W > H;
    const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));
    const gutter = Math.max(20, W * 0.04);
    this.stage.classList.toggle('wide', wide);

    const floor = H - (wide ? clamp(H * 0.115, 84, 108) : 88);
    const ko = wide ? clamp(H * 0.2, 92, 210) : clamp(H * 0.1, 60, 88);
    const top = wide ? 84 : 60;
    const most = wide ? Math.min(W * 0.5, 820) : Math.min(W - 32, 560);
    this.size = ko;

    /** Ko in the very middle, saying hello. */
    const hello = (): Layout => {
      const k = wide ? 1.6 : 1.9;
      const said = this.measure(this.script(0, true), most);
      return { ...this.layoutAlone(W, H / 2 + ko * k * 0.405, k, said.w), device: { x: 0, y: 0, w: W, h: H, r: 0 } };
    };
    /** The last step: Ko mid-screen again, above the buttons. */
    const alone = (i: number): Layout => {
      const k = wide ? 1.45 : 1.6;
      const said = this.measure(this.texts[i]!, most);
      // The last step's buttons are stacked, and take more of the height.
      const end = H - 176;
      const y = (end + said.h + 14 + ko * k * 0.9) / 2 + 16;
      return { ...this.layoutAlone(W, y, k, said.w), device: { x: 0, y: 0, w: W, h: end, r: 0 } };
    };
    const make = (i: number): Layout => {
      if (i === this.stops.length - 1) return alone(i);
      const at = (x: number): Pose => ({ x, y: floor, k: 1 });
      if (i === 0) {
        const x = gutter + ko * 0.5;
        const left = x + ko * 0.5 + (wide ? 30 : 20);
        const said = this.measure(this.script(0, false), Math.min(W - left - 16, 860));
        const beside = Math.max(wide ? 16 : 12, (ko * 0.82 - said.h) / 2);
        const room = Math.max(ko, said.h + beside) + (wide ? 34 : 20);
        return { ko: at(x), bubble: { x: left, w: said.w, beside }, device: { x: 0, y: top, w: W, h: Math.max(180, floor - room - top), r: 0 } };
      }
      if (!wide) {
        const w = most;
        const x = (W - w) / 2;
        const tallest = Math.max(...this.texts.slice(1).map((s) => this.measure(s, w).h));
        const room = floor - ko - tallest - 26 - top;
        const koX = x + ko / 2 + (w - ko) * [0, 0.12, 0.88, 0.2, 0.8, 0.5][i]!;
        const said = this.measure(this.texts[i]!, w);
        const bubble = { x: clamp(koX - said.w / 2, x, W - x - said.w), w: said.w };
        if (i === 5) {
          const dw = Math.min(w, room * 1.1);
          const dh = Math.min(room, dw * 1.02);
          return { ko: at(koX), bubble, device: { x: (W - dw) / 2, y: top + (room - dh) / 2, w: dw, h: dh, r: 0 } };
        }
        const dh = Math.min(room, 734);
        const dw = (dh * 360) / 734;
        return { ko: at(koX), bubble, device: { x: (W - dw) / 2, y: top + (room - dh) / 2, w: dw, h: dh, r: dw * 0.11 } };
      }
      if (i === 5) {
        const ww = Math.min(W * 0.6, (floor - top - 10) * 1.3, 1040);
        const wh = ww / 1.3;
        const bw = Math.min(W - ww - gutter * 2 - 32, 480);
        const said = this.measure(this.texts[i]!, bw);
        const koX = gutter + bw * 0.45;
        return {
          ko: at(koX),
          bubble: { x: Math.max(gutter, koX - said.w / 2), w: said.w },
          device: { x: W - gutter - ww, y: floor - wh - 10, w: ww, h: wh, r: 0 },
        };
      }
      const phoneH = Math.min(floor - top - 20, 780);
      const phoneW = (phoneH * 360) / 734;
      const right = i % 2 === 1;
      const mid = Math.min(W * 0.5, 720);
      const said = this.measure(this.texts[i]!, Math.min(W * 0.42, 640));
      const koX = W / 2 + (right ? -1 : 1) * mid * 0.4;
      return {
        ko: at(koX),
        bubble: { x: clamp(koX - said.w / 2, gutter, W - gutter - said.w), w: said.w },
        device: { x: W / 2 + (right ? 1 : -1) * mid * 0.46 - phoneW / 2, y: floor - phoneH - 20, w: phoneW, h: phoneH, r: phoneW * 0.11 },
      };
    };
    this.centre = hello();
    this.layouts = this.stops.map((_, i) => make(i));

    this.stage.style.setProperty('--floor', `${floor}px`);
    this.ko.resize(ko, 1.9);
    this.body.style.width = this.body.style.height = `${ko}px`;
    this.scenes.forEach((s, i) => {
      const d = this.layouts[i]!.device;
      if (s.fill) s.resize!(d.w, d.h);
      else if (s.resize) s.resize(d.w < 560 ? 520 : 960, ((d.w < 560 ? 520 : 960) * d.h) / d.w);
      Object.assign(s.el.style, {
        width: `${s.fill ? d.w : s.w}px`,
        height: `${s.fill ? d.h : s.h}px`,
        transform: `translate(-50%, -50%) scale(${s.fill ? 1 : d.w / s.w})`,
      });
    });
    this.device.classList.add('instant');
    // Mid-glide, a resize lands Ko where it was going.
    if (this.opening === 'moving') this.opening = null;
    this.pose = this.from = this.to = this.current.ko;
    this.hopAt = -9;
    this.arrange();
    void this.device.offsetWidth;
    this.device.classList.remove('instant');
  }

  private layoutAlone(W: number, y: number, k: number, w: number) {
    return { ko: { x: W / 2, y, k }, bubble: { x: (W - w) / 2, w } };
  }

  /** What Ko says now: the hello alone in the opening, the rest of it after. */
  private script(step = this.step, opening = this.opening != null) {
    const all = this.texts[step]!;
    return step ? all : opening ? all.slice(0, 1) : all.slice(1);
  }

  /** The step's layout, or the opening one. */
  private get current() {
    return this.opening === 'asleep' || this.opening === 'centre' ? this.centre : this.layouts[this.step]!;
  }

  /** The bubble's size for `text`, at most `w` wide. */
  private measure(text: string[], w: number) {
    const ghost = this.bubble.cloneNode(false) as HTMLElement;
    ghost.classList.add('ghost');
    Object.assign(ghost.style, { width: 'max-content', maxWidth: `${w}px`, left: '0' });
    ghost.append(h('div.lines', null, ...text.map((l) => h('p', null, ...written(l)))));
    this.stage.append(ghost);
    const size = { w: Math.ceil(parseFloat(getComputedStyle(ghost).width)) + 1, h: ghost.offsetHeight };
    ghost.remove();
    return size;
  }

  /** Puts the device and the bubble where the current step wants them. */
  private arrange() {
    const l = this.current;
    const d = this.layouts[this.step]!.device;
    Object.assign(this.device.style, {
      transform: `translate(${d.x}px, ${d.y}px)`,
      width: `${d.w}px`,
      height: `${d.h}px`,
      borderRadius: `${d.r}px`,
    });
    this.device.classList.toggle('framed', !this.scenes[this.step]!.fill && !this.scenes[this.step]!.bare);
    this.stage.classList.toggle('alone', this.opening != null);
    this.stage.classList.toggle('asleep', this.opening === 'asleep');
    this.stage.classList.toggle('finale', this.step === this.stops.length - 1);
    this.scenes.forEach((s, i) => s.el.classList.toggle('on', i === this.step));
    Object.assign(this.bubble.style, {
      left: `${l.bubble.x}px`,
      width: `${l.bubble.w}px`,
      bottom: `${this.stage.clientHeight - l.ko.y + (l.bubble.beside ?? this.size * l.ko.k * 0.98 + 12)}px`,
    });
    this.bubble.classList.toggle('beside', l.bubble.beside != null);
    this.bubble.style.setProperty('--tail', `${l.ko.x - l.bubble.x}px`);
  }

  private travel(to: Pose, height: number, seconds = HOP) {
    this.from = this.pose;
    this.to = to;
    this.hopHigh = height;
    this.hopFor = seconds;
    this.hopAt = reducedMotion.matches ? -9 : this.now;
  }

  /** The opening's second half: Ko leaps down to its corner, then the photos show. */
  private leaveCentre() {
    if (this.opening !== 'centre') return;
    this.opening = 'moving';
    this.voice.hush();
    this.bubble.classList.remove('up');
    this.landed = false;
    this.travel(this.layouts[0]!.ko, 1.7, LEAP);
  }

  private show(step: number, first = false) {
    step = Math.min(step, this.stops.length - 1);
    this.step = step;
    if (!first) this.opening = null;
    this.reached = Math.max(this.reached, step);
    // The next stop opens a moment later, so one long swipe cannot run on.
    setTimeout(() => this.gate(), first ? 0 : 450);
    this.arrange();
    const to = this.current.ko;
    if (first) this.pose = this.from = this.to = to;
    else this.travel(to, 0.6 + (Math.abs(to.x - this.pose.x) / this.stage.clientWidth) * 1.3);

    this.landed = false;
    this.voice.hush();
    this.write(step);
    // Not read out twice, by Ko and by a screen reader.
    this.live.textContent = first || this.voice.on ? '' : this.texts[step]!.join(' ');
    this.bubble.classList.remove('up');
    this.sceneAt = this.now + 0.3;
    // When Ko will have landed.
    this.sayAt = this.now + HOP + 0.12;

    const last = step === this.stops.length - 1;
    this.back.disabled = step === 0;
    this.next.textContent = last ? 'Try it yourself' : 'Next';
    this.dots.forEach((d, i) => d.classList.toggle('on', i === step));
    this.dots.forEach((d, i) => d.classList.toggle('past', i < step));
    this.dots[0]!.parentElement!.setAttribute('aria-label', `Step ${step + 1} of ${this.stops.length}`);
  }

  /** Sets out a step's lines, all still unsaid. */
  private write(step: number) {
    this.shown = -1;
    this.skipped = false;
    let at = 0;
    const shown = this.script(step);
    this.plan = [...shown, ...(this.voice.on ? this.asides[step]! : [])].map((line, i) => {
      const l = { line, at, for: this.voice.seconds(line), due: true, shown: i < shown.length };
      at += l.for + (BREATH[step] ?? LINE_PAUSE);
      return l;
    });
    this.lines.replaceChildren(...shown.map((l) => h('p', null, h('span'), h('span.unsaid', null, ...written(l)))));
  }

  /** Says the lines up to `t` seconds in; returns whether Ko is still talking. */
  private speak(t: number): boolean {
    let n = 0;
    let talking = false;
    for (const l of this.plan) {
      const into = t - l.at;
      // Letters keep a little ahead of the voice, as eyes do of ears.
      const pace = (l.for * 0.88) / l.line.length;
      if (l.shown) n += reducedMotion.matches && t > 0 ? l.line.length : Math.min(l.line.length, Math.max(0, Math.floor(into / pace)));
      if (into > 0 && into < l.for) talking = true;
      if (into > 0 && l.due) {
        l.due = false;
        if (into < 0.4) this.voice.say(l.line);
      }
    }
    if (n !== this.shown) {
      this.shown = n;
      let left = n;
      this.plan.forEach(({ line, shown }, i) => {
        if (!shown) return;
        const [said, unsaid] = this.lines.children[i]!.children;
        const to = upTo(line, left);
        said!.replaceChildren(...written(line.slice(0, to)));
        unsaid!.replaceChildren(...written(line.slice(to)));
        left -= line.length;
      });
    }
    return talking;
  }

  /** Where the scene is: at each cue as its line begins, and done with the last word. */
  private played(now: number): number {
    const { cues, end } = this.scenes[this.step]!;
    const last = this.plan.at(-1)!;
    const keys: [number, number][] = [
      [this.sceneAt, 0],
      ...this.plan.slice(1).map((l, i): [number, number] => [this.sayAt + l.at, cues[i] ?? end]),
      [this.sayAt + last.at + last.for, end],
    ];
    const i = keys.findIndex(([at]) => now < at);
    if (i < 0) return end;
    if (i === 0) return 0;
    const [[from, a], [to, b]] = [keys[i - 1]!, keys[i]!];
    return a + (b - a) * seg(now, from, to);
  }

  private start(at: number) {
    this.landed = true;
    this.sayAt = at + 0.12;
    this.bubble.classList.add('up');
  }

  private tick = () => {
    this.frame = requestAnimationFrame(this.tick);
    const now = this.now;

    // Ko, on its feet or in the air.
    const u = seg(now, this.hopAt, this.hopAt + this.hopFor);
    const jump = hop(u, this.size * 0.55 * this.hopHigh);
    const way = jump.along;
    const { from, to } = this;
    this.pose = { x: from.x + (to.x - from.x) * way, y: from.y + (to.y - from.y) * way, k: from.k + (to.k - from.k) * ease(way) };
    // It pops up, a little too big, then settles.
    const u0 = (this.opening === 'asleep' || this.opening === 'centre') && !reducedMotion.matches ? seg(now, this.born + 0.15, this.born + 0.7) : 1;
    const pop = 1 + 2.4 * (u0 - 1) ** 3 + 1.4 * (u0 - 1) ** 2;
    const { x, y } = this.pose;
    const k = this.pose.k * pop;
    const ko = this.size;
    this.body.style.transform = `translate(${x - ko / 2}px, ${y - ko * 0.905 - jump.lift}px) scale(${jump.sx * k}, ${jump.sy * k})`;
    const air = Math.min(1, jump.lift / ko);
    this.shadow.style.transform = `translate(${x}px, ${y}px) translate(-50%, -50%) scale(${(ko / 100) * k * (1 - 0.4 * air)}, 1)`;
    this.shadow.style.opacity = String(1 - 0.6 * air);

    if (this.opening === 'moving' && u >= 1) {
      // Settled: it says the rest, and the photos can come.
      this.opening = null;
      this.landed = true;
      this.write(0);
      this.sayAt = now + 0.15;
      this.sceneAt = now;
      this.arrange();
      this.bubble.classList.add('up');
    }
    // Then it speaks.
    if (!this.landed && !this.opening && u >= 1) this.start(now);
    if (!this.landed && this.opening === 'centre' && now > this.wokeAt + 0.5) this.start(now);
    const said = this.skipped ? Infinity : this.landed || this.opening === 'moving' ? now - this.sayAt : 0;
    const talking = this.speak(said);
    if (this.opening === 'centre' && this.landed && said > this.plan[0]!.for + READ) this.leaveCentre();
    this.ko.talking = talking;
    if (this.opening === 'asleep') this.ko.mood = 'asleep';
    else this.ko.mood = u > 0 && u < 1 ? 'surprised' : talking ? 'calm' : 'happy';
    // Sending the visitor to the button, it looks at it.
    if (talking) this.ko.look = { x: 0, y: said > (this.plan.find((l) => !l.shown)?.at ?? Infinity) ? 1 : 0.25 };
    else if (this.opening === 'asleep') this.ko.look = { x: 0, y: 0.25 };
    else if (this.pointer && now - this.pointer.at < 2.5) this.ko.lookAt(this.pointer.x, this.pointer.y);
    else {
      const d = this.layouts[this.step]!.device;
      const ahead = this.current.bubble.beside == null && this.scenes[this.step]!.fill;
      this.ko.look = ahead ? { x: 0, y: 0 } : { x: Math.max(-1, Math.min(1, (d.x + d.w / 2 - x) / (ko * 2))), y: -0.7 };
    }
    this.ko.draw(now);

    // And the device plays along, then holds still.
    const s = this.scenes[this.step]!;
    s.update(this.opening ? 0 : reducedMotion.matches ? s.end : this.played(now));
  };
}
