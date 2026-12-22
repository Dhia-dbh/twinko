/// Full screen: swipe between the photos of a group, tap one to keep it.
import { count, formatBytes, formatTime } from '../core/format';
import type { Group } from '../core/session';
import { h } from '../dom';
import { icon } from '../icons';
import { reducedMotion } from '../ko';

interface State {
  group: Group;
  at: number;
  keepOne: boolean;
  keep: Set<string>;
  place?: string | undefined;
  source: string;
}

export class Viewer {
  private readonly el = h('dialog.viewer.on-film', { 'aria-label': 'Full screen photo' }) as HTMLDialogElement;
  private s!: State;
  private slides: HTMLElement[] = [];
  private track!: HTMLElement;

  /** `act` hears each change; `commit` means the group is decided. */
  constructor(private readonly on: { act(keep: Set<string>, commit: boolean): void }) {
    document.body.append(this.el);
    this.el.addEventListener('keydown', (e) => this.key(e));
    this.el.addEventListener('close', () => this.el.replaceChildren());
    addEventListener('resize', () => this.el.open && this.go(this.s.at, true));
  }

  open(s: State) {
    this.s = { ...s, keep: new Set(s.keep) };
    this.build();
    if (!this.el.open) this.el.showModal();
    this.go(this.s.at, true);
    this.el.querySelector<HTMLElement>('.icon-btn')!.focus();
  }

  close() {
    this.el.close();
  }

  private build() {
    const { group } = this.s;
    const n = group.photos.length;
    this.slides = group.photos.map((p, i) =>
      h(
        'div.v-slide',
        null,
        h(
          'button',
          { onclick: () => this.tap(i) },
          h('img', { src: p.full, alt: p.name, draggable: 'false' }),
          h('span.tap', null, 'Tap to keep'),
          h('span.badge.on', null, icon('check', 22)),
        ),
      ),
    );
    this.track = h('div.v-track', { onscroll: () => this.scrolled() }, ...this.slides);
    this.el.replaceChildren(
      h(
        'header',
        null,
        h('button.icon-btn', { 'aria-label': 'Close full screen', onclick: () => this.close() }, icon('back')),
        h('h3', null, h('span', { role: 'status' }), h('small', null, this.s.keepOne ? 'Tap the photo to keep it and move on' : 'Tap the photo to keep or drop it')),
      ),
      this.track,
      h('button.icon-btn.v-prev', { 'aria-label': 'Previous photo', onclick: () => this.go(this.s.at - 1) }, icon('prev', 32)),
      h('button.icon-btn.v-next', { 'aria-label': 'Next photo', onclick: () => this.go(this.s.at + 1) }, icon('next', 32)),
      h('div.v-strip', null, ...group.photos.map((p, i) => h('button', { 'aria-label': `Photo ${i + 1} of ${n}`, onclick: () => this.go(i) }, h('img', { src: p.preview, alt: '' })))),
      h(
        'div.keep-bar',
        null,
        h('div.v-meta', null, h('b'), h('small'), h('small')),
        h('button.btn.fill', { onclick: () => this.next() }),
      ),
    );
    this.refresh();
  }

  private refresh() {
    const { group, at, keep, keepOne, place, source } = this.s;
    const n = group.photos.length;
    const p = group.photos[at]!;
    const $ = <T extends HTMLElement>(q: string) => this.el.querySelector<T>(q)!;
    $('header span').textContent = `${at + 1} of ${n}`;
    this.slides.forEach((s, i) => {
      const kept = !keepOne && keep.has(group.photos[i]!.id);
      s.classList.toggle('kept', kept);
      s.querySelector('button')!.setAttribute('aria-pressed', String(kept));
      s.inert = i !== at;
    });
    this.el.querySelectorAll('.v-strip button').forEach((b, i) => b.classList.toggle('on', i === at));
    $<HTMLButtonElement>('.v-prev').disabled = at === 0;
    $<HTMLButtonElement>('.v-next').disabled = at === n - 1;
    const [a, b, c] = $('.v-meta').children;
    a!.textContent = [p.takenAt == null ? 'No date' : formatTime(p.takenAt), source].join(' · ');
    b!.textContent = place ?? '';
    c!.textContent = `${p.width}×${p.height} · ${formatBytes(p.bytes)}`;
    const k = $<HTMLButtonElement>('.keep-bar .btn');
    k.textContent = keepOne || keep.size === n ? `Keep all ${n}` : keep.size ? `Keep ${keep.size} of ${n}` : 'Tap photos to keep';
    k.disabled = !keepOne && !keep.size;
    k.setAttribute('aria-label', keepOne ? `Keep all ${count(n, 'photo')}` : k.textContent);
  }

  private go(i: number, instant = false) {
    if (i < 0 || i >= this.slides.length) return;
    this.s.at = i;
    this.track.scrollTo({ left: i * this.track.clientWidth, behavior: instant || reducedMotion.matches ? 'instant' : 'smooth' });
    this.refresh();
  }

  private scrolled() {
    const at = Math.round(this.track.scrollLeft / this.track.clientWidth);
    // Mid-glide to a photo picked further along, the frames between are not it.
    if (Math.abs(this.track.scrollLeft - at * this.track.clientWidth) > 2 || at === this.s.at || !this.slides[at]) return;
    this.s.at = at;
    this.refresh();
  }

  private tap(i: number) {
    const id = this.s.group.photos[i]!.id;
    if (this.s.keepOne) return this.on.act(new Set([id]), true);
    if (!this.s.keep.delete(id)) this.s.keep.add(id);
    this.on.act(new Set(this.s.keep), false);
    this.refresh();
  }

  private next() {
    this.on.act(this.s.keepOne ? new Set(this.s.group.photos.map((p) => p.id)) : new Set(this.s.keep), true);
  }

  private key(e: KeyboardEvent) {
    if (e.key === 'ArrowLeft') this.go(this.s.at - 1);
    else if (e.key === 'ArrowRight') this.go(this.s.at + 1);
    else if (e.key === 'f') this.close();
    else if (e.key === ' ' && !(e.target as HTMLElement).closest('.keep-bar, header, .v-strip, .v-prev, .v-next')) this.tap(this.s.at);
    else return;
    e.preventDefault();
  }
}
