/// The page's side of the model worker: one library of photos, analysed once,
/// grouped again as often as the visitor likes.
import { groupPhotos, paramsFor, type Item } from '../core/grouper';
import type { Group, Photo } from '../core/session';
import manifest from '../../../app/assets/models/manifest.json';
import type { FromWorker, ModelName, ToWorker } from './protocol';

export const MAX_PHOTOS = 30;

interface Entry {
  photo: Photo;
  item: Item;
}

export interface Hooks {
  loading(done: number, total: number): void;
  /** A photo has been looked at; `photo` is null when it could not be read. */
  seen(index: number, photo: Photo | null): void;
}

export class Engine {
  private worker: Worker | null = null;
  private listeners = new Set<(m: FromWorker) => void>();
  private entries: Entry[] = [];
  private urls: string[] = [];
  private places = new Map<string, string>();
  private run = 0;
  files: File[] = [];
  /** Average time the model took per photo, in ms. */
  pace = 0;

  constructor(private readonly onPlace: () => void) {}

  private post(m: ToWorker) {
    if (!this.worker) {
      this.worker = new Worker(new URL('./worker.ts', import.meta.url), { type: 'module' });
      this.worker.onmessage = ({ data }: MessageEvent<FromWorker>) => {
        if (data.type === 'place') {
          this.places.set(data.id, data.name);
          this.onPlace();
        }
        for (const l of this.listeners) l(data);
      };
      this.worker.onerror = (e) => {
        for (const l of this.listeners) l({ type: 'load-failed', error: e.message || 'The model could not start' });
      };
    }
    this.worker.postMessage(m);
  }

  /** Looks at every file. Rejects if the model cannot be loaded. */
  async analyse(files: File[], model: ModelName, hooks: Hooks): Promise<{ unreadable: number }> {
    const run = ++this.run;
    this.forget();
    this.files = files;
    const found: (Entry | null)[] = files.map(() => null);
    let unreadable = 0;
    let total = 0;
    let left = files.length;

    await new Promise<void>((resolve, reject) => {
      const listen = (m: FromWorker) => {
        if (run !== this.run) {
          this.listeners.delete(listen);
          return;
        }
        if (m.type === 'loading') hooks.loading(m.done, m.total);
        else if (m.type === 'load-failed') {
          this.listeners.delete(listen);
          this.worker?.terminate();
          this.worker = null;
          reject(new Error(m.error));
        } else if (m.type === 'ready') files.forEach((file, i) => this.post({ type: 'analyse', id: `${run}:${i}`, run, file }));
        else if (m.type === 'photo' || m.type === 'unreadable') {
          const i = Number(m.id.split(':')[1]);
          if (m.type === 'photo') {
            const file = files[i]!;
            const full = this.url(file);
            const photo: Photo = {
              id: m.id,
              name: file.name,
              bytes: file.size,
              width: m.width,
              height: m.height,
              takenAt: m.takenAt,
              lat: m.lat,
              lon: m.lon,
              full,
              preview: m.preview ? this.url(m.preview) : full,
            };
            found[i] = { photo, item: { embedding: m.embedding, dhash: m.dhash, takenAt: m.takenAt, lat: m.lat, lon: m.lon } };
            total += m.ms;
            hooks.seen(i, photo);
          } else {
            unreadable++;
            hooks.seen(i, null);
          }
          if (--left === 0) {
            this.listeners.delete(listen);
            resolve();
          }
        }
      };
      this.listeners.add(listen);
      this.post({ type: 'load', model });
    });

    // Newest first, undated photos last by file time, as a scan orders them.
    const order = (e: Entry) => e.photo.takenAt ?? files[Number(e.photo.id.split(':')[1])]!.lastModified;
    this.entries = found.filter((e) => e != null).sort((a, b) => order(b) - order(a));
    this.pace = total / Math.max(1, this.entries.length);
    return { unreadable };
  }

  group(model: ModelName, strictness: number): Group[] {
    const groups = groupPhotos(
      this.entries.map((e) => e.item),
      paramsFor(manifest[model], strictness),
    ).map((g) => ({
      ...g,
      photos: g.members
        .map((i) => this.entries[i]!.photo)
        .sort((a, b) => (a.takenAt ?? Infinity) - (b.takenAt ?? Infinity) || b.width - a.width),
    }));
    const newest = (g: Group) => Math.max(...g.photos.map((p) => p.takenAt ?? 0));
    groups.sort((a, b) => newest(b) - newest(a));
    for (const g of groups) {
      const p = g.photos.find((x) => x.lat != null);
      if (p && !this.places.has(p.id)) this.post({ type: 'place', id: p.id, lat: p.lat!, lon: p.lon! });
    }
    return groups;
  }

  placeOf(photos: Photo[]): string | undefined {
    const p = photos.find((x) => x.lat != null);
    return p && this.places.get(p.id);
  }

  /** Drops the current run. The worker lives on with its model loaded, so
   *  the next photos need no connection. */
  stop() {
    this.run++;
    this.listeners.clear();
    if (this.worker) this.post({ type: 'cancel', before: this.run });
  }

  /** Lets go of every photo. */
  forget() {
    for (const u of this.urls) URL.revokeObjectURL(u);
    this.urls = [];
    this.entries = [];
    this.places.clear();
  }

  private url(b: Blob) {
    const u = URL.createObjectURL(b);
    this.urls.push(u);
    return u;
  }
}
