/// The review: which photos each group keeps, with undo. A port of
/// app/lib/core/review_session.dart, minus the trip to the trash.
import type { Reason } from './grouper';

export interface Photo {
  id: string;
  name: string;
  bytes: number;
  width: number;
  height: number;
  takenAt: number | null;
  lat: number | null;
  lon: number | null;
  /** Object URLs: a light preview for tiles, the file itself for full screen. */
  preview: string;
  full: string;
}

export interface Group {
  photos: Photo[];
  reason: Reason;
  low: number;
  high: number;
}

export interface Decision {
  group: number;
  keep: Set<string>;
  dropped: Set<string>;
  freed: number;
}

/** Index of the photo to suggest: most pixels, then largest file. */
export function suggested(g: Group): number {
  let best = 0;
  g.photos.forEach((p, i) => {
    const b = g.photos[best]!;
    const d = p.width * p.height - b.width * b.height;
    if (d > 0 || (d === 0 && p.bytes > b.bytes)) best = i;
  });
  return best;
}

export class ReviewSession {
  readonly decisions: Decision[] = [];
  private readonly latest = new Map<number, Decision>();
  /** The group on screen; null once every group is reviewed. */
  index: number | null;

  constructor(readonly groups: Group[]) {
    this.index = this.nextOpen(-1);
  }

  get current(): Group {
    return this.groups[this.index!]!;
  }
  decisionFor(i: number) {
    return this.latest.get(i);
  }
  isReviewed(i: number) {
    return this.latest.has(i);
  }
  get reviewed() {
    return this.latest.size;
  }
  get canUndo() {
    return this.decisions.length > 0;
  }
  /** Everything the decisions so far would free. */
  get freed() {
    return [...this.latest.values()].reduce((s, d) => s + d.freed, 0);
  }
  get dropped() {
    return [...this.latest.values()].reduce((s, d) => s + d.dropped.size, 0);
  }
  get trimmed() {
    return [...this.latest.values()].filter((d) => d.dropped.size > 0).length;
  }

  /** Keeps `keep` in group `i`, marks the rest, and moves on if it was on screen. */
  record(keep: Set<string>, i = this.index!): void {
    const g = this.groups[i]!;
    const out = g.photos.filter((p) => !keep.has(p.id));
    const dropped = new Set(out.map((p) => p.id));
    const before = this.latest.get(i);
    if (!before || before.dropped.size !== dropped.size || [...dropped].some((id) => !before.dropped.has(id))) {
      const d: Decision = {
        group: i,
        keep: new Set(g.photos.filter((p) => keep.has(p.id)).map((p) => p.id)),
        dropped,
        freed: out.reduce((s, p) => s + p.bytes, 0),
      };
      this.decisions.push(d);
      this.latest.set(i, d);
    }
    if (i === this.index) this.index = this.nextOpen(i);
  }

  /** Takes back the latest decision and shows its group again. */
  undo(): Decision {
    const d = this.decisions.pop()!;
    const before = this.decisions.findLast((x) => x.group === d.group);
    if (before) this.latest.set(d.group, before);
    else this.latest.delete(d.group);
    this.index = d.group;
    return d;
  }

  private nextOpen(after: number): number | null {
    const n = this.groups.length;
    for (let k = 1; k <= n; k++) {
      const i = (after + k) % n;
      if (!this.isReviewed(i)) return i;
    }
    return null;
  }
}
