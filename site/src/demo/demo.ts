/// TwinKO in the page: the app's review, on the visitor's photos or ours.
import { fit, place } from '../core/fit';
import { count, formatBytes, frameNumber, groupDate, groupTime } from '../core/format';
import { ReviewSession, suggested, type Group, type Photo } from '../core/session';
import { h } from '../dom';
import { icon } from '../icons';
import { Ko, reducedMotion } from '../ko';
import { mark } from '../marks';
import { Engine, MAX_PHOTOS } from './engine';
import type { ModelName } from './protocol';
import { Viewer } from './viewer';

const samples = import.meta.glob<string>('../assets/samples/*.jpg', { eager: true, query: '?url', import: 'default' });
const TYPES = 'image/jpeg,image/png,image/webp,image/avif,image/gif,image/bmp';
const DOUBLE_TAP = 300;
const pause = (ms: number) => new Promise((r) => setTimeout(r, reducedMotion.matches ? Math.min(ms, 300) : ms));

export class Demo {
  private readonly root = document.querySelector<HTMLElement>('#try')!;
  private readonly panel = this.root.querySelector<HTMLElement>('.panel')!;
  private readonly line = this.root.querySelector<HTMLElement>('.ko-line')!;
  private readonly strictness = this.root.querySelector<HTMLInputElement>('#strictness')!;
  private readonly models = [...this.root.querySelectorAll<HTMLButtonElement>('[data-model]')];
  private readonly modelNote = this.root.querySelector<HTMLElement>('.model-note')!;
  private readonly toast = this.root.querySelector<HTMLElement>('.toast')!;
  private readonly picker = h('input', { type: 'file', accept: TYPES, multiple: true, hidden: true, 'aria-label': 'Choose photos' });
  private readonly ko = new Ko('#161616');
  private readonly engine = new Engine(() => this.refreshPlace());
  private readonly viewer: Viewer;

  private model: ModelName = 'mobile';
  private session: ReviewSession | null = null;
  private keepOne = true;
  private keep = new Set<string>();
  private busy = false;
  private isSample = false;
  private refreshPlace = () => {};
  private relayout: (() => void) | null = null;
  private lastTap: { id: string; at: number } | null = null;
  private pick = 0;

  constructor() {
    this.root.append(this.picker);
    this.picker.onchange = () => {
      const files = [...this.picker.files!];
      this.picker.value = '';
      if (files.length) void this.start(files, false);
    };
    for (const type of ['dragenter', 'dragover', 'dragleave', 'drop'] as const) {
      this.root.addEventListener(type, (e) => {
        if (!e.dataTransfer?.types.includes('Files')) return;
        e.preventDefault();
        this.panel.classList.toggle('dropping', type === 'dragenter' || type === 'dragover');
        if (type === 'drop' && e.dataTransfer.files.length) void this.start([...e.dataTransfer.files], false);
      });
    }

    for (const b of this.models) b.onclick = () => this.setModel(b.dataset['model'] as ModelName);
    this.strictness.oninput = () => this.regroup();
    this.panel.addEventListener('keydown', (e) => this.key(e));
    new ResizeObserver(() => this.relayout?.()).observe(this.panel);

    this.viewer = new Viewer({
      act: (keep, commit) => {
        this.keep = keep;
        if (commit) this.commit(keep, true);
        else this.review();
      },
    });

    const box = this.root.querySelector<HTMLElement>('.ko-spot')!;
    box.append(this.ko.el);
    box.onclick = () => this.ko.poke();
    const size = () => this.ko.resize(innerWidth < 700 ? 72 : 112);
    size();
    addEventListener('resize', size);
    let frame = 0;
    const tick = () => {
      frame = requestAnimationFrame(tick);
      const t = performance.now() / 1000;
      this.ko.talking = t < this.quietAt;
      this.ko.draw(t);
    };
    addEventListener('pointermove', (e) => this.ko.lookAt(e.clientX, e.clientY));
    new IntersectionObserver(([e]) => {
      cancelAnimationFrame(frame);
      if (e!.isIntersecting) frame = requestAnimationFrame(tick);
    }).observe(box);
    this.welcome();
  }

  // --- Ko -------------------------------------------------------------------

  private quietAt = 0;
  private say(text: string, mood: Ko['mood'] = 'calm') {
    if (this.line.textContent !== text) {
      this.line.textContent = text;
      this.quietAt = performance.now() / 1000 + Math.min(1.8, text.length * 0.022);
    }
    this.ko.mood = mood;
  }

  private note(text: string, undo = false) {
    this.toast.replaceChildren(text, ...(undo ? [h('button', { onclick: () => this.undo() }, 'Undo')] : []));
    this.toast.classList.add('on');
    clearTimeout(this.toastTimer);
    this.toastTimer = window.setTimeout(() => this.toast.classList.remove('on'), 5000);
  }
  private toastTimer = 0;

  private show(view: string, ...children: (Node | false)[]) {
    this.relayout = null;
    this.refreshPlace = () => {};
    this.panel.dataset['view'] = view;
    this.panel.replaceChildren(...children.filter((c) => c !== false));
  }

  // --- Choosing photos --------------------------------------------------------

  private welcome() {
    this.engine.forget();
    this.session = null;
    this.root.classList.remove('has-photos');
    this.say('Your turn!\nUse my photos, or up to 30 of yours.', 'happy');
    const fan = ['0467', '0468', '0469'].map((n, i) => {
      const m = mark(i === 1, 2);
      m.draw(1);
      return h('div', null, h('img', { src: samples[`../assets/samples/IMG_${n}.jpg`], alt: '', loading: 'lazy' }), m.el);
    });
    this.show(
      'welcome',
      h(
        'div.choice.film.on-film',
        null,
        h('div.fan', null, ...fan),
        h('h3', null, 'My sample photos'),
        h('p', null, `${Object.keys(samples).length} photos: friends, selfies, a dog, a few trips.`),
        h('button.btn.fill', { onclick: () => this.useSamples() }, 'Use sample photos'),
      ),
      h(
        'div.choice.own',
        null,
        h('button.slot', { type: 'button', onclick: () => this.picker.click() }, icon('library', 40), h('span.by-mouse', null, 'Drop photos here, or click to choose'), h('span.by-touch', null, 'Tap to choose photos')),
        h('h3', null, 'Your own photos'),
        h('p', null, `Up to ${MAX_PHOTOS}. A few takes of the same moment work best. They stay on this device.`),
        h('button.btn.fill', { onclick: () => this.picker.click() }, 'Choose photos'),
      ),
    );
  }

  private async useSamples() {
    this.say('Fetching my sample photos…');
    try {
      let files = await Promise.all(
        Object.entries(samples).map(async ([path, url]) => {
          const res = await fetch(url);
          if (!res.ok) throw new Error(`HTTP ${res.status}`);
          return new File([await res.blob()], path.split('/').at(-1)!, { type: 'image/jpeg', lastModified: 0 });
        }),
      );
      // Newest first, as a gallery is. The two forwarded copies came in later than their twins.
      files.sort((a, b) => b.name.localeCompare(a.name));
      const [late, later] = files.filter((f) => f.name.includes('WA'));
      files = files.filter((f) => !f.name.includes('WA'));
      files.splice(3, 0, late!);
      files.splice(14, 0, later!);
      await this.start(files, true);
    } catch {
      this.welcome();
      this.say('I could not fetch the sample photos. Check your connection and try again.', 'surprised');
    }
  }

  // --- Looking at them ----------------------------------------------------------

  private async start(files: File[], sample: boolean) {
    const images = files.filter((f) => f.type.startsWith('image/') || /\.(jpe?g|png|webp|avif|gif|bmp|hei[cf])$/i.test(f.name));
    if (images.length < 2) {
      this.welcome();
      this.say(images.length ? 'I need at least two photos to compare.' : 'Those are not photos I can read. Try JPEG, PNG or WebP.', 'surprised');
      return;
    }
    const used = images.slice(0, MAX_PHOTOS);
    if (images.length > MAX_PHOTOS) this.note(`This demo takes ${MAX_PHOTOS} photos, so it uses the first ${MAX_PHOTOS} of ${images.length}.`);
    this.isSample = sample;
    await this.analyse(used);
  }

  private async analyse(files: File[]) {
    this.engine.stop();
    this.busy = true;
    this.session = null;
    this.root.classList.add('has-photos');
    this.lock(true);

    const frames = files.map((f, i) => h('div.frame', null, h('span', null, frameNumber(f.name, i)), h('div')));
    const stage = h('span', null, 'Loading the model');
    const percent = h('span');
    const bar = h('i');
    const sheet = h('div.strip-grid', null, ...frames);
    this.show(
      'working',
      h('div.film-sheet', null, sheet, h('div.track', null, bar), h('p.legend', { role: 'status' }, stage, percent)),
      h('button.btn.text.cancel', { onclick: () => (this.engine.stop(), this.lock(false), this.welcome()) }, 'Cancel'),
    );
    const progress = (u: number) => {
      bar.style.transform = `scaleX(${u})`;
      percent.textContent = `${Math.floor(u * 100)}%`;
    };
    progress(0);
    this.say('Waking up…');

    let seen = 0;
    const shown = new Map<string, HTMLElement>();
    const t0 = performance.now();
    let t1 = t0;
    try {
      const { unreadable } = await this.engine.analyse(files, this.model, {
        loading: (done, total) => {
          stage.textContent = `Loading the model · ${formatBytes(done)} of ${formatBytes(total)}`;
          progress(done / total);
          if (done >= total) stage.textContent = 'Starting the model';
          t1 = performance.now();
        },
        seen: (i, photo) => {
          seen++;
          stage.textContent = `Looking at photos · ${seen} of ${files.length}`;
          progress(seen / files.length);
          if (seen === 1) this.say('Looking at each photo, right in your browser.');
          const f = frames[i]!;
          if (photo) {
            f.lastElementChild!.append(h('img', { src: photo.preview, alt: '' }));
            shown.set(photo.id, f);
          } else f.classList.add('unreadable');
        },
      });
      const took = (performance.now() - t1) / 1000;
      this.busy = false;
      this.lock(false);
      const groups = this.engine.group(this.model, this.strict);
      if (unreadable) this.note(`${count(unreadable, 'photo')} could not be read by this browser and ${unreadable === 1 ? 'was' : 'were'} left out.`);
      if (seen - unreadable < 2) {
        this.welcome();
        this.say('I could not read those files. Try JPEG, PNG or WebP photos.', 'surprised');
        return;
      }
      if (groups.length) {
        this.say(`Found ${count(groups.length, 'group')} of twins in ${took < 10 ? took.toFixed(1) : Math.round(took)} seconds.`, 'happy');
        await this.gather(sheet, groups, shown);
      }
      if (!this.busy) this.open(groups);
    } catch (e) {
      console.error(e);
      this.busy = false;
      this.lock(false);
      this.show(
        'message',
        h('h3', null, 'The model did not load'),
        h('p', null, 'It needs a recent browser and a connection for the first download.'),
        h('div.actions', null, h('button.btn.fill', { onclick: () => this.analyse(files) }, 'Try again'), h('button.btn.line', { onclick: () => this.welcome() }, 'Start over')),
      );
      this.say('Something went wrong on my side. Shall we try again?', 'surprised');
    }
  }

  /** Draws a line round each group where it lies, as twins are neighbours in
   *  most galleries. Then any that strayed fly over to join theirs. */
  private async gather(sheet: HTMLElement, groups: Group[], shown: Map<string, HTMLElement>) {
    const all = [...sheet.children] as HTMLElement[];
    const still = reducedMotion.matches;
    const outline = (set: HTMLElement, delay: number) => {
      set.insertAdjacentHTML('beforeend', '<svg aria-hidden="true"><rect x="1.5" y="1.5" rx="9" pathLength="1"/></svg>');
      set.lastElementChild!.firstElementChild!.animate([{ strokeDashoffset: 1 }, { strokeDashoffset: 0 }], { delay, duration: still ? 0 : 500, easing: 'ease-in-out', fill: 'both' });
    };
    const strays: { el: HTMLElement; set: HTMLElement; before: boolean }[] = [];
    const homes = groups
      .map((g) => {
        const at = g.photos.map((p) => all.indexOf(shown.get(p.id)!)).sort((a, b) => a - b);
        const runs: number[][] = [];
        for (const i of at) {
          if (runs.at(-1)?.at(-1) === i - 1) runs.at(-1)!.push(i);
          else runs.push([i]);
        }
        return { at, home: runs.reduce((a, b) => (b.length > a.length ? b : a)) };
      })
      .sort((a, b) => a.home[0]! - b.home[0]!);
    const grouped = new Set(homes.flatMap((g) => g.at));
    all.forEach((el, i) => el.classList.toggle('alone', !grouped.has(i)));
    this.slide(all, () =>
      homes.forEach(({ at, home }, k) => {
        const set = h('div.together');
        all[home[0]!]!.before(set);
        set.append(...home.map((i) => all[i]!));
        outline(set, 150 + k * 110);
        for (const i of at) if (!home.includes(i)) strays.push({ el: all[i]!, set, before: i < home[0]! });
      }),
    );
    await pause(still ? 900 : 750 + homes.length * 110);
    for (const [k, { el, set, before }] of strays.entries()) {
      if (!sheet.isConnected) return;
      const from = set.offsetWidth;
      this.slide(all, () => (before ? set.prepend(el) : set.lastElementChild!.before(el)), el);
      if (!still) set.lastElementChild!.animate([{ width: `${from}px`, left: before ? `${set.offsetWidth - from}px` : 0 }, { width: `${set.offsetWidth}px`, left: 0 }], { duration: 800, easing: 'ease-in-out' });
      // The first few one by one; a crowd need not queue.
      await pause(still ? 0 : k < 3 ? 950 : 120);
    }
    await pause(1100);
  }

  /** Runs `change` and lets every frame glide to its new place, `lifted` above the rest. */
  private slide(all: HTMLElement[], change: () => void, lifted?: HTMLElement) {
    const before = all.map((el) => el.getBoundingClientRect());
    change();
    if (reducedMotion.matches) return;
    all.forEach((el, i) => {
      const a = before[i]!;
      const b = el.getBoundingClientRect();
      const [x, y] = [a.left - b.left, a.top - b.top];
      if (el === lifted) {
        el.animate(
          [
            { transform: `translate(${x}px, ${y}px)`, zIndex: 3 },
            { transform: `translate(${x}px, ${y - 8}px) scale(1.25)`, zIndex: 3, offset: 0.2 },
            { transform: 'translate(0, -8px) scale(1.25)', zIndex: 3, offset: 0.8 },
            { transform: 'none', zIndex: 3 },
          ],
          { duration: 900, easing: 'ease-in-out' },
        );
      } else if (x || y) el.animate([{ transform: `translate(${x}px, ${y}px)` }, { transform: 'none' }], { duration: 700, easing: 'cubic-bezier(.16, 1, .3, 1)' });
    });
  }

  private open(groups: Group[]) {
    if (!groups.length) {
      this.session = null;
      this.say('No twins here. Every photo looks like its own moment.');
      this.show(
        'message',
        h('h3', null, 'No look-alikes found'),
        h('p', null, 'Slide “Grouping” towards “More groups” to be less strict, or add a few takes of the same scene.'),
        h('div.actions', null, h('button.btn.fill', { onclick: () => this.picker.click() }, 'Choose other photos'), h('button.btn.line', { onclick: () => this.useSamples() }, 'Use sample photos')),
      );
      return;
    }
    this.session = new ReviewSession(groups);
    this.reset();
    this.review();
  }

  // --- Settings ---------------------------------------------------------------

  private get strict() {
    return Number(this.strictness.value);
  }

  private lock(on: boolean) {
    this.strictness.disabled = on;
    for (const b of this.models) b.disabled = on;
  }

  private setModel(m: ModelName) {
    if (m === this.model) return;
    this.model = m;
    for (const b of this.models) b.setAttribute('aria-pressed', String(b.dataset['model'] === m));
    this.modelNote.textContent = m === 'mobile' ? 'MobileNetV4 · 5 MB · runs on any phone' : 'DINOv2-S · 25 MB · better at re-framed shots';
    if (this.engine.files.length && this.root.classList.contains('has-photos')) void this.analyse(this.engine.files);
  }

  private regroup() {
    this.strictness.setAttribute('aria-valuetext', this.strict < 0 ? 'Group more eagerly' : this.strict > 0 ? 'Only near-identical' : 'Balanced');
    if (this.busy || !this.root.classList.contains('has-photos')) return;
    const had = this.session?.reviewed;
    const ids = (gs?: Group[]) => gs?.map((g) => g.photos.map((p) => p.id).join()).join('|');
    const groups = this.engine.group(this.model, this.strict);
    const same = ids(groups) === ids(this.session?.groups);
    // Nothing moved, so the review goes on where it was.
    if (same && this.session) return void this.say(`Still ${count(groups.length, 'group')}: these twins are clear-cut.`, 'happy');
    this.open(groups);
    if (groups.length) this.say(`${count(groups.length, 'group')} with this setting.`, 'happy');
    if (had) this.note('The groups changed, so the review starts again.');
  }

  // --- Reviewing --------------------------------------------------------------

  private get reviewed() {
    const s = this.session!;
    return s.index != null && s.isReviewed(s.index);
  }

  /** What is picked when a group opens: its last choice, else the suggestion. */
  private reset() {
    const s = this.session!;
    this.pick++;
    if (s.index == null) return;
    const d = s.decisionFor(s.index);
    this.keep = d ? new Set(d.keep) : new Set([s.current.photos[suggested(s.current)]!.id]);
  }

  private commit(keep: Set<string>, stay = false) {
    const s = this.session!;
    const g = s.current;
    const gone = g.photos.length - g.photos.filter((p) => keep.has(p.id)).length;
    s.record(keep);
    this.reset();
    this.review(1);
    if (!keep.size && s.index != null) this.note(`${count(gone, 'photo')} marked for the trash.`, true);
    if (stay) {
      if (s.index == null) this.viewer.close();
      else this.openViewer(0);
    }
  }

  private undo() {
    const s = this.session;
    if (!s?.canUndo) return;
    this.toast.classList.remove('on');
    const d = s.undo();
    this.reset();
    if (d.keep.size) this.keep = new Set(d.keep);
    this.review(-1);
  }

  private openViewer(i: number) {
    const s = this.session!;
    this.viewer.open({
      group: s.current,
      at: i,
      keepOne: this.keepOne && !this.reviewed,
      keep: this.keep,
      place: this.engine.placeOf(s.current.photos),
      source: this.isSample ? 'Samples' : 'Your photos',
    });
  }

  private why(g: Group) {
    const alike = g.high - g.low < 0.01 ? g.low.toFixed(2) : `${g.low.toFixed(2)}–${g.high.toFixed(2)}`;
    const label = { burst: 'Taken together and look alike', lookalike: 'Look alike', copy: 'Copies of one photo' }[g.reason];
    return `${label} · similarity ${alike}`;
  }

  /** Draws the group on screen; `from` says which side it comes in from. */
  private review(from = 0) {
    const s = this.session!;
    if (s.index == null) return this.done();
    const g = s.current;
    const keepOne = this.keepOne && !this.reviewed;
    const n = g.photos.length;
    const best = suggested(g);
    const pick = this.pick;
    const focused = this.panel.contains(document.activeElement) ? [...this.panel.querySelectorAll('.hit')].indexOf(document.activeElement!) : -1;
    const hadFocus = this.panel.contains(document.activeElement);

    const tiles = g.photos.map((p, i) => {
      const kept = !keepOne && this.keep.has(p.id);
      return h(
        `div.tile${keepOne ? '' : kept ? '.kept' : '.dropped'}`,
        null,
        h(
          'button.hit',
          {
            'aria-label': `Photo ${i + 1} of ${n}, ${p.name}, ${formatBytes(p.bytes)}${keepOne ? (i === best ? ', suggested. Keep this one' : '. Keep this one') : ''}`,
            'aria-pressed': keepOne ? null : String(kept),
            onclick: () => this.tap(p, i),
          },
          h('img.shot', { src: p.preview, alt: '', draggable: 'false' }),
        ),
        h(`span.badge${keepOne ? '' : kept ? '.check' : '.ring'}`, null, kept && icon('check', 22)),
        keepOne && i === best && h('span.pill.best', null, icon('star', 14), 'Best'),
        keepOne && i < 9 && h('span.pill.key', null, String(i + 1)),
        h('button.expand', { 'aria-label': `See photo ${i + 1} full screen`, onclick: () => this.openViewer(i) }, icon('expand', 18)),
      );
    });
    const area = h('div.tiles', null, ...tiles);
    const when = h('span');
    const seg = (one: boolean, label: string, i: 'touch' | 'doneAll') =>
      h('button', { 'aria-pressed': String(one === keepOne), disabled: this.reviewed, onclick: () => this.setMode(one) }, icon(i, 18), label);
    const all = keepOne || this.keep.size === n;

    this.show(
      'review',
      h(
        'div.app-bar',
        null,
        h(
          'button.counter',
          { 'aria-label': `Group ${s.index + 1} of ${s.groups.length}. See all groups`, onclick: () => this.browse() },
          icon('grid', 22),
          h('span', null, h('b', null, `${s.index + 1} of ${s.groups.length}`), s.freed > 0 && h('small', null, `${formatBytes(s.freed)} to free`)),
        ),
        h('span.grow'),
        h('button.icon-btn', { 'aria-label': 'Undo', title: 'Undo', disabled: !s.canUndo, onclick: () => this.undo() }, icon('undo')),
        h('button.btn.text', { onclick: () => this.welcome() }, 'Start over'),
      ),
      h('div.segmented', { role: 'group', 'aria-label': 'How many to keep' }, seg(true, 'Keep one', 'touch'), seg(false, 'Keep several', 'doneAll')),
      h('div.when', null, when, h('small', null, this.why(g))),
      area,
      h(
        'div.keep-bar',
        null,
        h('button.btn.delete', { onclick: () => this.commit(new Set()) }, icon('trash', 20), 'Delete all'),
        h(
          'button.btn.fill',
          {
            disabled: !keepOne && !this.keep.size,
            onclick: () => pick === this.pick && this.commit(keepOne ? new Set(g.photos.map((p) => p.id)) : this.keep),
          },
          all ? `Keep all ${n}` : this.keep.size ? `Keep ${this.keep.size} of ${n}` : 'Tap photos to keep',
        ),
      ),
    );

    this.refreshPlace = () => {
      const where = this.engine.placeOf(g.photos);
      when.textContent = [groupTime(g.photos) ?? 'No date', where].filter(Boolean).join(' · ');
    };
    this.refreshPlace();
    const ratios = g.photos.map((p) => p.width / p.height).sort((a, b) => a - b);
    const aspect = Math.min(2, Math.max(0.5, ratios[ratios.length >> 1]!));
    this.relayout = () => {
      const w = area.clientWidth;
      const hh = area.clientHeight - 8;
      const f = fit(n, aspect, w, hh);
      place(n, f, w, hh).forEach((p, i) => Object.assign(tiles[i]!.style, { left: `${p.x}px`, top: `${p.y}px`, width: `${f.w}px`, height: `${f.h}px` }));
    };
    this.relayout();
    if (from && !reducedMotion.matches) {
      area.animate([{ opacity: 0, transform: `translateX(${from * 60}px)` }, { opacity: 1, transform: 'none' }], { duration: 320, easing: 'cubic-bezier(.16, 1, .3, 1)' });
    }
    // Drawing again must not lose the keyboard's place.
    if (hadFocus) tiles[Math.min(n - 1, Math.max(0, from ? 0 : focused))]!.querySelector<HTMLElement>('.hit')!.focus({ preventScroll: true });
  }

  private setMode(one: boolean) {
    this.keepOne = one;
    this.review();
  }

  /** Acts on the first tap; a second one soon after opens full screen instead. */
  private tap(p: Photo, i: number) {
    const now = performance.now();
    const again = this.lastTap?.id === p.id && now - this.lastTap.at < DOUBLE_TAP;
    this.lastTap = again ? null : { id: p.id, at: now };
    if (this.keepOne && !this.reviewed) {
      const pick = ++this.pick;
      if (again) {
        this.review();
        return this.openViewer(i);
      }
      [...this.panel.querySelectorAll('.tile')].forEach((el, k) => {
        el.classList.add(k === i ? 'kept' : 'dropped');
        const b = el.querySelector('.badge')!;
        b.classList.add(k === i ? 'check' : 'bin');
        b.replaceChildren(icon(k === i ? 'check' : 'trash', k === i ? 22 : 18));
      });
      setTimeout(() => pick === this.pick && this.commit(new Set([p.id])), DOUBLE_TAP);
      return;
    }
    if (!this.keep.delete(p.id)) this.keep.add(p.id);
    this.review();
    if (again) this.openViewer(i);
  }

  /** The desktop app's keys. */
  private key(e: KeyboardEvent) {
    const s = this.session;
    if (!s || this.busy) return;
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'z') {
      e.preventDefault();
      return this.undo();
    }
    if (e.ctrlKey || e.metaKey || e.altKey || this.panel.dataset['view'] !== 'review') return;
    const hits = [...this.panel.querySelectorAll<HTMLButtonElement>('.hit')];
    const at = hits.indexOf(document.activeElement as HTMLButtonElement);
    const cols = new Set(hits.map((b) => b.parentElement!.style.left)).size;
    const step = { ArrowRight: 1, ArrowLeft: -1, ArrowDown: cols, ArrowUp: -cols }[e.key];
    const several = !this.keepOne || this.reviewed;
    if (step) hits[at < 0 ? 0 : Math.min(hits.length - 1, Math.max(0, at + step))]!.focus();
    else if (/^[1-9]$/.test(e.key) && hits[+e.key - 1]) hits[+e.key - 1]!.click();
    else if (e.key === 'Enter' && at >= 0 && several && this.keep.size) this.commit(this.keep);
    else if (e.key === 'f' && at >= 0) this.openViewer(at);
    else if (e.key === 'a') this.commit(new Set(s.current.photos.map((p) => p.id)));
    else if (e.key === 'Delete') this.commit(new Set());
    else if (e.key === 'm' && !this.reviewed) this.setMode(!this.keepOne);
    else if (e.key === 'g') this.browse();
    else return;
    e.preventDefault();
  }

  // --- All groups, and the end --------------------------------------------------

  private browse() {
    const s = this.session!;
    const card = (g: Group, i: number) => {
      const d = s.decisionFor(i);
      const strip = g.photos.slice(0, 3);
      const place = this.engine.placeOf(g.photos);
      return h(
        `div.group-card${i === s.index ? '.now' : ''}`,
        null,
        h(
          'button',
          {
            'aria-label': `Group ${i + 1}, ${count(g.photos.length, 'photo')}${d ? ', reviewed' : ''}`,
            onclick: () => {
              s.index = i;
              this.reset();
              this.review(1);
            },
          },
          h('span.trio', null, ...strip.map((p) => h(`img${d && !d.keep.has(p.id) ? '.out' : ''}`, { src: p.preview, alt: '', loading: 'lazy' })), g.photos.length > 3 && h('em', null, `+${g.photos.length - 3}`)),
          h('b', null, groupDate(g.photos) ?? 'No date'),
          h('small', null, d ? `Kept ${d.keep.size} of ${g.photos.length}` : (place ?? count(g.photos.length, 'photo'))),
        ),
      );
    };
    const cards = (done: boolean) => s.groups.flatMap((g, i) => (s.isReviewed(i) === done ? [card(g, i)] : []));
    const section = (title: string, list: HTMLElement[]) => list.length > 0 && h('section', null, h('h4', null, title), h('div.cards', null, ...list));
    const left = s.groups.length - s.reviewed;
    this.show(
      'groups',
      h(
        'div.app-bar',
        null,
        h('button.icon-btn', { 'aria-label': 'Back to the review', onclick: () => this.review(-1) }, icon('back')),
        h('h3', null, 'All groups', h('small', null, `${s.reviewed} reviewed · ${left} to review`)),
      ),
      h('div.scroll', null, section('Reviewed', cards(true)), section('To review', cards(false))),
    );
    this.panel.querySelector<HTMLElement>('.icon-btn')!.focus({ preventScroll: true });
  }

  private done() {
    const s = this.session!;
    this.say(s.dropped ? 'All done!\nThat’s the whole app.' : 'All done, and you kept everything.', 'happy');
    this.show(
      'done',
      h('div.app-bar', null, h('h3', null, 'Review done')),
      h(
        'div.done-body',
        null,
        h('b.big', null, s.dropped ? formatBytes(s.freed) : 'Nothing to delete'),
        h(
          'p',
          null,
          s.dropped
            ? `${count(s.dropped, 'photo')} from ${count(s.trimmed, 'group')} would now move to the trash. In this demo nothing was deleted: your files are as you left them.`
            : 'You kept every photo.',
        ),
        h('p.muted', null, `The model spent ${Math.max(1, Math.round(this.engine.pace))} ms on each photo, on this device.`),
      ),
      h(
        'div.stack',
        null,
        h('button.btn.line', { onclick: () => this.browse() }, icon('grid', 20), 'All groups'),
        h('a.btn.fill', { href: '#get' }, 'Get TwinKO'),
        h('div', null, h('button.btn.text', { onclick: () => this.undo() }, 'Undo last group'), h('button.btn.text', { onclick: () => this.welcome() }, 'Try other photos')),
      ),
    );
  }
}

