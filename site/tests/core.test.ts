import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { dhash } from '../src/core/dhash';
import { details } from '../src/core/exif';
import { fit } from '../src/core/fit';
import { frameNumber, formatBytes, groupTime } from '../src/core/format';
import { groupPhotos, hamming, paramsFor, type Item } from '../src/core/grouper';
import { tourLines, unvoiced } from '../scripts/tour-lines.ts';
import { ReviewSession, suggested, type Group, type Photo } from '../src/core/session';

// The cases of app/test/core_test.dart, on the port.
let seed = 1;
const rnd = () => ((seed = (seed * 16807) % 2147483647) - 1) / 2147483646;
const vec = (base: number, jitter: number) => {
  const v = Float32Array.from({ length: 64 }, (_, k) => (k % 7 === base % 7 ? 1 : 0) + (k === base ? 2 : 0) + rnd() * jitter);
  const n = Math.hypot(...v);
  return v.map((x) => x / n);
};
const item = (embedding: Float32Array, takenAt: number | null, more: Partial<Item> = {}): Item => ({
  embedding,
  takenAt,
  dhash: BigInt(Math.floor(rnd() * 2 ** 52)) * 4093n,
  lat: null,
  lon: null,
  ...more,
});
const params = { ...paramsFor({ weak: 0.7, strong: 0.95 }) };

describe('grouping', () => {
  it('groups a burst and leaves an unrelated photo alone', () => {
    const g = groupPhotos([item(vec(3, 0.2), 0), item(vec(3, 0.2), 2000), item(vec(3, 0.2), 4000), item(vec(40, 0.2), 6000)], params);
    expect(g).toHaveLength(1);
    expect(g[0]!.members).toEqual([0, 1, 2]);
    expect(g[0]!.reason).toBe('burst');
  });

  it('without dates only strong look-alikes group', () => {
    const a = vec(3, 0.05);
    const g = groupPhotos([item(a, null), item(a.slice(), null), item(vec(3, 1.4), null)], params);
    expect(g.map((x) => x.members)).toEqual([[0, 1]]);
    expect(g[0]!.reason).toBe('lookalike');
  });

  it('places far apart veto a burst', () => {
    const pair = [item(vec(3, 0.4), 0, { lat: 10, lon: 10 }), item(vec(3, 0.4), 1000, { lat: 11, lon: 10 })];
    const p = { ...params, weak: 0.5, strong: 0.999 };
    expect(groupPhotos(pair, p)).toEqual([]);
    expect(groupPhotos([pair[0]!, { ...pair[1]!, lat: 10 }], p)).toHaveLength(1);
  });

  it('the slider lets borderline pairs in or out', () => {
    const at = (cos: number) => Float32Array.from([cos, Math.sqrt(1 - cos * cos)]);
    const pair = [item(at(1), 0), item(at(0.75), 1000)];
    const found = [-1, 0, 1].map((s) => groupPhotos(pair, paramsFor({ weak: 0.72, strong: 0.9 }, s)).length);
    expect(found).toEqual([1, 1, 0]);
  });

  it('a matching hash marks a copy', () => {
    const g = groupPhotos([item(vec(3, 0.4), 0, { dhash: 5n }), item(vec(3, 0.4), null, { dhash: 7n })], { ...params, weak: 0.5, strong: 0.999 });
    expect(g[0]!.reason).toBe('copy');
  });
});

it('hashes like the app: one bit per neighbour that gets brighter', () => {
  const w = 90;
  const ramp = new Uint8ClampedArray(w * 80 * 4);
  for (let i = 0; i < w * 80; i++) ramp.fill((i % w) * 2, i * 4, i * 4 + 3);
  expect(dhash(ramp, w, 80)).toBe(0xffffffffffffffffn);
  expect(hamming(dhash(ramp, w, 80), 0n)).toBe(64);
});

const photo = (id: string, bytes = 100, width = 10): Photo => ({ id, name: `${id}.jpg`, bytes, width, height: 10, takenAt: null, lat: null, lon: null, preview: '', full: '' });
const group = (...photos: Photo[]): Group => ({ photos, reason: 'burst', low: 1, high: 1 });

describe('review', () => {
  const make = () => new ReviewSession([group(photo('a1'), photo('a2')), group(photo('b1'), photo('b2'), photo('b3')), group(photo('c1'), photo('c2'))]);

  it('moves on, counts what is freed, and wraps to skipped groups', () => {
    const s = make();
    s.index = 1;
    s.record(new Set(['b1']));
    expect([s.index, s.freed, s.dropped]).toEqual([2, 200, 2]);
    s.record(new Set(['c1', 'c2']));
    expect(s.index).toBe(0);
    s.record(new Set());
    expect([s.index, s.freed, s.trimmed]).toEqual([null, 400, 2]);
  });

  it('undo reopens the group, or brings back its earlier choice', () => {
    const s = make();
    s.record(new Set(['a1']));
    s.record(new Set(['a2']), 0);
    s.undo();
    expect([...s.decisionFor(0)!.keep]).toEqual(['a1']);
    s.undo();
    expect([s.isReviewed(0), s.index, s.canUndo]).toEqual([false, 0, false]);
  });

  it('suggests the most pixels, then the largest file', () => {
    expect(suggested(group(photo('a', 100, 10), photo('b', 50, 20), photo('c', 80, 20)))).toBe(2);
  });
});

it('formats as the app does', () => {
  expect([formatBytes(999), formatBytes(1500), formatBytes(123_456_789)]).toEqual(['999 B', '1.5 KB', '123 MB']);
  expect(frameNumber('IMG_20261012_102143.jpg', 0)).toBe('2143');
  expect(frameNumber('sunset.jpg', 4)).toBe('0005');
  const at = (m: number) => ({ ...photo('x'), takenAt: +new Date(2026, 9, 12, 10, m) });
  expect(groupTime([at(21), at(22)])).toBe('Mon 12 Oct 2026 · 10:21–10:22');
});

it('picks the columns that give the largest tiles', () => {
  expect(fit(4, 3 / 4, 328, 434).cols).toBe(2);
  expect(fit(3, 4 / 3, 328, 434).cols).toBe(1);
});

it('reads the date and place a camera wrote, and none from a stripped copy', async () => {
  const sample = (f: string) => details(readFileSync(new URL(`../src/assets/samples/${f}`, import.meta.url)));
  const d = await sample('IMG_0467.jpg');
  expect(d.takenAt).toBe(+new Date(2026, 9, 12, 10, 21, 40));
  expect(d.lat).toBeCloseTo(37.78);
  expect(d.lon).toBeCloseTo(-25.5);
  expect(await sample('IMG-WA0007.jpg')).toEqual({ takenAt: null, lat: null, lon: null });
});

it('has a recording for every line Ko says', () => {
  const root = new URL('..', import.meta.url).pathname;
  expect(tourLines(readFileSync(`${root}/index.html`, 'utf8')).length).toBeGreaterThan(10);
  expect(unvoiced(root)).toEqual([]);
});
