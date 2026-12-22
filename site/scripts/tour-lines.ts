import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

/** Every line Ko says in the tour, in order, from the page's own text; the
 *  hidden ones are only heard. */
export function tourLines(html: string): string[] {
  const stops = [...html.matchAll(/<div class="stop">(.*?)<\/div>/gs)].map((m) => m[1]!);
  return stops.flatMap((s) => [...s.matchAll(/<span(?: hidden)?>(.*?)<\/span>/g)].map((m) => m[1]!));
}

/** The lines with no clip, for the site in `root`. */
export function unvoiced(root: string): string[] {
  const voice = join(root, 'src/assets/voice');
  const clips = JSON.parse(readFileSync(join(voice, 'voice.json'), 'utf8')) as Record<string, { file: string }>;
  return tourLines(readFileSync(join(root, 'index.html'), 'utf8')).filter((l) => !clips[l] || !existsSync(join(voice, clips[l].file)));
}
