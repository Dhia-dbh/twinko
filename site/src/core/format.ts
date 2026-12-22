import type { Photo } from './session';

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

export function formatBytes(bytes: number): string {
  if (bytes < 1000) return `${bytes} B`;
  const units = ['KB', 'MB', 'GB', 'TB'];
  let v = bytes / 1000;
  let u = 0;
  while (v >= 1000 && u < units.length - 1) {
    v /= 1000;
    u++;
  }
  return `${v >= 100 ? Math.round(v) : v.toFixed(1)} ${units[u]}`;
}

export const count = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;

export function formatTime(ms: number): string {
  const d = new Date(ms);
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
}

const day = (d: Date) => `${d.getDate()} ${MONTHS[d.getMonth()]}`;

/** When a group was taken: "Mon 12 Oct 2026 · 10:21–10:22". Null without dates. */
export function groupTime(photos: Photo[]): string | null {
  const t = photos.flatMap((p) => (p.takenAt == null ? [] : [p.takenAt])).sort((a, b) => a - b);
  if (!t.length) return null;
  const a = new Date(t[0]!);
  const b = new Date(t.at(-1)!);
  const from = formatTime(+a);
  const to = formatTime(+b);
  const date = `${DAYS[a.getDay()]} ${day(a)} ${a.getFullYear()}`;
  if (a.toDateString() !== b.toDateString()) return `${date} · ${from} – ${day(b)} · ${to}`;
  return from === to ? `${date} · ${from}` : `${date} · ${from}–${to}`;
}

/** Short form for a card: "12 Oct · 10:21". */
export function groupDate(photos: Photo[]): string | null {
  const t = photos.find((p) => p.takenAt != null)?.takenAt;
  return t == null ? null : `${day(new Date(t))} · ${formatTime(t)}`;
}

/** The edge-print number of a frame: the last digits of its file name. */
export function frameNumber(name: string, i: number): string {
  const m = name.replace(/\.\w+$/, '').match(/(\d{1,4})\D*$/);
  return (m ? m[1]! : String(i + 1)).padStart(4, '0');
}
