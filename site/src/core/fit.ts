/// The review screen's layout rule: the column count that gives the largest
/// tiles that still fit (app/lib/ui/review_screen.dart, _GroupGrid).
export interface Fit {
  cols: number;
  w: number;
  h: number;
}

export function fit(n: number, aspect: number, w: number, h: number, gap = 8): Fit {
  let best: Fit = { cols: 1, w: 0, h: 0 };
  for (let cols = 1; cols <= n; cols++) {
    const rows = Math.ceil(n / cols);
    let tw = (w - gap * (cols - 1)) / cols;
    let th = tw / aspect;
    const max = (h - gap * (rows - 1)) / rows;
    if (th > max) {
      th = max;
      tw = th * aspect;
    }
    if (tw * th > best.w * best.h) best = { cols, w: tw, h: th };
  }
  return best;
}

/** Top-left corners of `n` tiles, rows centred, inside a w × h box. */
export function place(n: number, f: Fit, w: number, h: number, gap = 8): { x: number; y: number }[] {
  const rows = Math.ceil(n / f.cols);
  const top = (h - rows * f.h - (rows - 1) * gap) / 2;
  return Array.from({ length: n }, (_, i) => {
    const row = Math.floor(i / f.cols);
    const inRow = Math.min(f.cols, n - row * f.cols);
    const left = (w - inRow * f.w - (inRow - 1) * gap) / 2;
    return { x: left + (i % f.cols) * (f.w + gap), y: top + row * (f.h + gap) };
  });
}
