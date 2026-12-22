import { readFileSync, statSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { defaultClientConditions, defineConfig } from 'vite';
import { unvoiced } from './scripts/tour-lines.ts';

const at = (p: string) => fileURLToPath(new URL(p, import.meta.url));
const bytes = (p: string) => statSync(at(p)).size;

// `npm run preview` answers with the headers Vercel will send, so the security
// policy is tested before it is deployed.
const vercel = JSON.parse(readFileSync(at('./vercel.json'), 'utf8'));
const headers: Record<string, string> = Object.fromEntries(
  vercel.headers[0].headers.map((h: { key: string; value: string }) => [h.key, h.value]),
);
const isolation = {
  'Cross-Origin-Opener-Policy': 'same-origin',
  'Cross-Origin-Embedder-Policy': 'require-corp',
};

// Social cards need an absolute address; Vercel provides the production one.
const host = process.env.VERCEL_PROJECT_PRODUCTION_URL;
const origin = process.env.SITE_URL ?? (host ? `https://${host}` : '');

export default defineConfig({
  define: {
    __MODEL_BYTES__: JSON.stringify({
      mobile: bytes('../app/assets/models/mobilenetv4_small.onnx'),
      balanced: bytes('../app/assets/models/dinov2_small_q8.onnx'),
    }),
    __ENGINE_BYTES__: bytes('./node_modules/onnxruntime-web/dist/ort-wasm-simd-threaded.wasm'),
  },
  // The runtime is fetched as its own file, not inlined in the worker.
  resolve: { conditions: ['onnxruntime-web-use-extern-wasm', ...defaultClientConditions] },
  // The models, the places and the thresholds are the app's own files.
  assetsInclude: ['**/*.onnx', '**/*.tsv'],
  server: { fs: { allow: ['..'] }, headers: isolation },
  preview: { headers },
  worker: { format: 'es' },
  build: { target: 'es2023', assetsInlineLimit: 0 },
  optimizeDeps: { exclude: ['onnxruntime-web'] },
  plugins: [
    {
      // What Ko says and what is heard must match, to the letter.
      name: 'every-line-has-a-voice',
      apply: 'build',
      buildStart() {
        const missing = unvoiced(at('.'));
        if (missing.length) this.error(`No recording for: ${missing.join(' | ')}. Run scripts/make-voice.py.`);
      },
    },
    { name: 'site-origin', transformIndexHtml: (html) => html.replaceAll('%ORIGIN%', origin) },
  ],
});
