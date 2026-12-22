export type ModelName = 'mobile' | 'balanced';

export type ToWorker =
  | { type: 'load'; model: ModelName }
  | { type: 'analyse'; id: string; run: number; file: Blob }
  /** Skip what is still queued from runs before this one. */
  | { type: 'cancel'; before: number }
  | { type: 'place'; id: string; lat: number; lon: number };

export interface Analysed {
  type: 'photo';
  id: string;
  embedding: Float32Array;
  dhash: bigint;
  width: number;
  height: number;
  /** A lighter copy to show, or null when the file is already small. */
  preview: Blob | null;
  /** Time the model took. */
  ms: number;
  takenAt: number | null;
  lat: number | null;
  lon: number | null;
}

export type FromWorker =
  | Analysed
  | { type: 'loading'; done: number; total: number }
  | { type: 'ready'; model: ModelName; threads: number }
  | { type: 'load-failed'; error: string }
  | { type: 'unreadable'; id: string; error: string }
  | { type: 'place'; id: string; name: string };
