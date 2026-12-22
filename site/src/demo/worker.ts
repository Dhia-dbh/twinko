/// Everything that touches a photo's pixels, off the main thread and on the
/// visitor's machine: decode, read EXIF, run the model, look the place up.
/// The only requests made here fetch the model, its runtime and the list of
/// towns; no photo is ever part of one.
import * as ort from 'onnxruntime-web/wasm';
import ortWasm from 'onnxruntime-web/ort-wasm-simd-threaded.wasm?url';
import ortLoader from 'onnxruntime-web/ort-wasm-simd-threaded.mjs?url';
import fastUrl from '../../../app/assets/models/mobilenetv4_small.onnx?url';
import balancedUrl from '../../../app/assets/models/dinov2_small_q8.onnx?url';
import placesUrl from '../../../app/assets/places.tsv?url';
import manifest from '../../../app/assets/models/manifest.json';
import { dhash, toTensor } from '../core/dhash';
import { details } from '../core/exif';
import type { FromWorker, ModelName, ToWorker } from './protocol';

const URLS: Record<ModelName, string> = { mobile: fastUrl, balanced: balancedUrl };
const PREVIEW = 1280;

const post = (m: FromWorker, transfer: Transferable[] = []) => self.postMessage(m, { transfer });

let engine: Promise<void> | null = null;
let loaded: { name: ModelName; session: ort.InferenceSession } | null = null;

async function download(url: string, size: number, onBytes: (n: number) => void): Promise<Uint8Array> {
  const res = await fetch(url);
  if (!res.ok || !res.body) throw new Error(`HTTP ${res.status}`);
  const out = new Uint8Array(size);
  let at = 0;
  for (const reader = res.body.getReader(); ; ) {
    const { done, value } = await reader.read();
    if (done) break;
    out.set(value, at);
    at += value.length;
    onBytes(value.length);
  }
  if (at !== size) throw new Error('The download was cut short');
  return out;
}

async function load(name: ModelName) {
  if (loaded?.name === name) return;
  const needEngine = !engine;
  const total = __MODEL_BYTES__[name] + (needEngine ? __ENGINE_BYTES__ : 0);
  let got = 0;
  const onBytes = (n: number) => post({ type: 'loading', done: (got += n), total });

  const model = download(URLS[name], __MODEL_BYTES__[name], onBytes);
  engine ??= download(ortWasm, __ENGINE_BYTES__, onBytes).then((wasm) => {
    ort.env.wasm.wasmBinary = wasm.buffer as ArrayBuffer;
    ort.env.wasm.wasmPaths = { mjs: new URL(ortLoader, self.location.origin).href };
    // Threads need a cross-origin isolated page; one is plenty without it.
    ort.env.wasm.numThreads = self.crossOriginIsolated ? Math.min(4, Math.max(1, navigator.hardwareConcurrency - 1)) : 1;
  });
  try {
    await Promise.all([engine, model]);
  } catch (e) {
    engine = null;
    throw e;
  }
  await loaded?.session.release();
  loaded = null;
  loaded = { name, session: await ort.InferenceSession.create(await model, { executionProviders: ['wasm'] }) };
}

function draw(src: CanvasImageSource, w: number, h: number) {
  const canvas = new OffscreenCanvas(w, h);
  const g = canvas.getContext('2d', { willReadFrequently: true })!;
  g.imageSmoothingQuality = 'high';
  g.drawImage(src, 0, 0, w, h);
  return { canvas, g };
}

async function analyse(id: string, file: Blob) {
  const { name, session } = loaded!;
  const spec = manifest[name];
  const bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' });
  const { width, height } = bitmap;

  const k = Math.min(1, PREVIEW / Math.max(width, height));
  const small = draw(bitmap, Math.max(1, Math.round(width * k)), Math.max(1, Math.round(height * k)));
  bitmap.close();
  const preview = k < 1 ? await small.canvas.convertToBlob({ type: 'image/jpeg', quality: 0.86 }) : null;

  // Short side to the model's size, then a centre crop.
  const scale = spec.size / Math.min(width, height);
  const w = Math.max(spec.size, Math.round(width * scale));
  const h = Math.max(spec.size, Math.round(height * scale));
  const { data } = draw(small.canvas, w, h).g.getImageData(0, 0, w, h);

  const t0 = performance.now();
  const input = new ort.Tensor('float32', toTensor(data, w, h, spec.size, spec.mean, spec.std), [1, 3, spec.size, spec.size]);
  const output = (await session.run({ pixel_values: input }))['embedding']!;
  const raw = output.data as Float32Array;
  const norm = Math.hypot(...raw.subarray(0, spec.dim)) || 1;
  const embedding = Float32Array.from(raw.subarray(0, spec.dim), (v) => v / norm);
  const ms = performance.now() - t0;
  input.dispose();
  output.dispose();

  post(
    { type: 'photo', id, embedding, dhash: dhash(data, w, h), width, height, preview, ms, ...(await details(file)) },
    [embedding.buffer],
  );
}

interface Towns {
  names: string[];
  lat: Float32Array;
  lon: Float32Array;
}
let towns: Promise<Towns> | null = null;

async function loadTowns(): Promise<Towns> {
  const countries = new Map<string, string>();
  const names: string[] = [];
  const lat: number[] = [];
  const lon: number[] = [];
  for (const line of (await (await fetch(placesUrl)).text()).split('\n')) {
    const c = line.split('\t');
    if (line.startsWith('=')) countries.set(c[0]!.slice(1), c[1]!);
    else if (c.length === 4) {
      names.push(`${c[0]}, ${countries.get(c[1]!) ?? c[1]}`);
      lat.push(+c[2]!);
      lon.push(+c[3]!);
    }
  }
  return { names, lat: Float32Array.from(lat), lon: Float32Array.from(lon) };
}

/** Nearest town of 5,000+ people; just the country beyond about 50 km. */
async function place(id: string, lat: number, lon: number) {
  const t = await (towns ??= loadTowns());
  const k = Math.cos((lat * Math.PI) / 180);
  let best = -1;
  let bestD = Infinity;
  for (let i = 0; i < t.lat.length; i++) {
    const dy = t.lat[i]! - lat;
    let dx = Math.abs(t.lon[i]! - lon);
    if (dx > 180) dx = 360 - dx;
    dx *= k;
    const d = dx * dx + dy * dy;
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  if (best < 0) return;
  const name = t.names[best]!;
  post({ type: 'place', id, name: bestD > 0.2 ? name.slice(name.lastIndexOf(', ') + 2) : name });
}

// One message at a time: photos are decoded and dropped in turn, so memory
// stays flat however many there are.
let queue: Promise<unknown> = Promise.resolve();
let oldest = 0;
self.onmessage = ({ data }: MessageEvent<ToWorker>) => {
  if (data.type === 'cancel') {
    oldest = data.before;
    return;
  }
  queue = queue.then(async () => {
    try {
      if (data.type === 'load') {
        await load(data.model);
        post({ type: 'ready', model: data.model, threads: ort.env.wasm.numThreads ?? 1 });
      } else if (data.type === 'analyse') {
        if (data.run >= oldest) await analyse(data.id, data.file);
      } else {
        await place(data.id, data.lat, data.lon);
      }
    } catch (e) {
      const error = e instanceof Error ? e.message : String(e);
      if (data.type === 'load') post({ type: 'load-failed', error });
      else if (data.type === 'analyse') post({ type: 'unreadable', id: data.id, error });
      else towns = null; // no connection: the date is shown without the place
    }
  });
};
