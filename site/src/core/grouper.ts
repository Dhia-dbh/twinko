/// The app's grouping (app/lib/core/grouper.dart) for a handful of photos:
/// same thresholds, same rules, every pair compared.

export interface GroupingParams {
  /** Similarity that is enough when time (and place) also agree. */
  weak: number;
  /** Similarity that is enough on its own. */
  strong: number;
  burstMs: number;
  maxMeters: number;
  /** dHash distance at or below which a photo is a resized copy. */
  copyBits: number;
}

export interface Item {
  embedding: Float32Array;
  dhash: bigint;
  /** Capture time in ms, or null when the photo carries none. */
  takenAt: number | null;
  lat: number | null;
  lon: number | null;
}

export type Reason = 'burst' | 'lookalike' | 'copy';

export interface Grouped {
  members: number[];
  reason: Reason;
  /** Lowest and highest similarity between its photos. */
  low: number;
  high: number;
}

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

/** `strictness` in [-1, 1]: negative groups more eagerly, positive less. */
export function paramsFor(model: { weak: number; strong: number }, strictness = 0): GroupingParams {
  return {
    weak: clamp(model.weak + 0.08 * strictness, 0.3, 0.99),
    strong: clamp(model.strong + 0.05 * strictness, 0.5, 0.995),
    burstMs: 90_000,
    maxMeters: 150,
    copyBits: 6,
  };
}

export function dot(a: Float32Array, b: Float32Array): number {
  let s = 0;
  for (let i = 0; i < a.length; i++) s += a[i]! * b[i]!;
  return s;
}

function cosine(a: Float32Array, b: Float32Array): number {
  return dot(a, b) / Math.sqrt(dot(a, a) * dot(b, b) + 1e-12);
}

export function hamming(a: bigint, b: bigint): number {
  let x = a ^ b;
  let c = 0;
  while (x) {
    x &= x - 1n;
    c++;
  }
  return c;
}

export function metersApart(a: Item, b: Item): number {
  if (a.lat == null || b.lat == null || a.lon == null || b.lon == null) return 0; // unknown: no veto
  const rad = Math.PI / 180;
  const h =
    Math.sin(((b.lat - a.lat) * rad) / 2) ** 2 +
    Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(((b.lon - a.lon) * rad) / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.sqrt(h));
}

interface Edge {
  i: number;
  j: number;
  sim: number;
  kind: Reason;
}

/**
 * Candidate pairs are photos taken close together that look at least weakly
 * alike, and any two that look strongly alike or are copies, whatever their
 * dates. Pairs merge strongest first, and only while the merged group stays
 * coherent, so a slow drift of photos never collapses into one group.
 */
export function groupPhotos(items: Item[], p: GroupingParams): Grouped[] {
  const n = items.length;
  const edges: Edge[] = [];
  for (let j = 1; j < n; j++) {
    for (let i = 0; i < j; i++) {
      const a = items[i]!;
      const b = items[j]!;
      const inBurst =
        a.takenAt != null &&
        b.takenAt != null &&
        Math.abs(a.takenAt - b.takenAt) <= p.burstMs &&
        metersApart(a, b) <= p.maxMeters;
      const sim = dot(a.embedding, b.embedding);
      if (sim >= p.strong) edges.push({ i, j, sim, kind: inBurst ? 'burst' : 'lookalike' });
      else if (sim >= p.weak && hamming(a.dhash, b.dhash) <= p.copyBits) edges.push({ i, j, sim, kind: 'copy' });
      else if (sim >= p.weak && inBurst) edges.push({ i, j, sim, kind: 'burst' });
    }
  }
  edges.sort((a, b) => b.sim - a.sim);

  const parent = items.map((_, i) => i);
  const members = items.map((_, i) => [i]);
  const sum = items.map((it) => it.embedding);
  const kinds = items.map(() => new Set<Reason>());
  const find = (x: number): number => (parent[x] === x ? x : (parent[x] = find(parent[x]!)));

  for (const e of edges) {
    const ra = find(e.i);
    const rb = find(e.j);
    if (ra === rb) continue;
    const grown = members[ra]!.length > 1 || members[rb]!.length > 1;
    if (e.kind !== 'copy' && grown && cosine(sum[ra]!, sum[rb]!) < p.weak) continue;
    const [big, small] = members[ra]!.length >= members[rb]!.length ? [ra, rb] : [rb, ra];
    const a = sum[big]!;
    const b = sum[small]!;
    parent[small] = big;
    members[big]!.push(...members[small]!);
    sum[big] = a.map((v, k) => v + b[k]!);
    for (const k of kinds[small]!) kinds[big]!.add(k);
    kinds[big]!.add(e.kind);
  }

  const out: Grouped[] = [];
  for (let r = 0; r < n; r++) {
    if (find(r) !== r || members[r]!.length < 2) continue;
    const m = members[r]!.sort((a, b) => a - b);
    let low = 1;
    let high = 0;
    for (const i of m) {
      for (const j of m) {
        if (i >= j) continue;
        const s = dot(items[i]!.embedding, items[j]!.embedding);
        low = Math.min(low, s);
        high = Math.max(high, s);
      }
    }
    const k = kinds[r]!;
    const reason: Reason = k.has('burst') ? 'burst' : k.size === 1 && k.has('copy') ? 'copy' : 'lookalike';
    out.push({ members: m, reason, low, high });
  }
  return out;
}
