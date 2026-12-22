/// 64-bit difference hash, bit for bit the app's (app/lib/engine/image_prep.dart).
export function dhash(rgba: Uint8ClampedArray, w: number, h: number): bigint {
  const cells = new Float64Array(72);
  for (let cy = 0; cy < 8; cy++) {
    const y0 = Math.floor((cy * h) / 8);
    const y1 = Math.floor(((cy + 1) * h) / 8);
    for (let cx = 0; cx < 9; cx++) {
      const x0 = Math.floor((cx * w) / 9);
      const x1 = Math.floor(((cx + 1) * w) / 9);
      let sum = 0;
      for (let sy = 0; sy < 4; sy++) {
        const y = y0 + Math.floor(((y1 - y0) * sy) / 4);
        for (let sx = 0; sx < 4; sx++) {
          const i = (y * w + x0 + Math.floor(((x1 - x0) * sx) / 4)) * 4;
          sum += 0.299 * rgba[i]! + 0.587 * rgba[i + 1]! + 0.114 * rgba[i + 2]!;
        }
      }
      cells[cy * 9 + cx] = sum;
    }
  }
  let hash = 0n;
  for (let cy = 0; cy < 8; cy++) {
    for (let cx = 0; cx < 8; cx++) {
      hash = (hash << 1n) | (cells[cy * 9 + cx + 1]! > cells[cy * 9 + cx]! ? 1n : 0n);
    }
  }
  return hash;
}

/** Centre-crops to `size` and normalises to a channel-first tensor. */
export function toTensor(rgba: Uint8ClampedArray, w: number, h: number, size: number, mean: number[], std: number[]) {
  const out = new Float32Array(3 * size * size);
  const left = Math.trunc((w - size) / 2);
  const top = Math.trunc((h - size) / 2);
  const plane = size * size;
  for (let y = 0; y < size; y++) {
    let src = ((top + y) * w + left) * 4;
    let dst = y * size;
    for (let x = 0; x < size; x++, src += 4, dst++) {
      for (let c = 0; c < 3; c++) out[c * plane + dst] = (rgba[src + c]! / 255 - mean[c]!) / std[c]!;
    }
  }
  return out;
}
