/// Ko's voice: a short clip for each line, recorded ahead by
/// scripts/make-voice.py. Browsers keep a page silent until it is clicked,
/// tapped or typed at, so `wake` has to be called from one of those.
import clips from './assets/voice/voice.json';

const urls = import.meta.glob<string>('./assets/voice/*.mp3', { eager: true, query: '?url', import: 'default' });
const files = clips as Record<string, { file: string; seconds: number }>;

export class Voice {
  private context: AudioContext | null = null;
  private readonly data = new Map<string, Promise<ArrayBuffer | null>>();
  private readonly ready = new Map<string, AudioBuffer>();
  private playing: { source: AudioBufferSourceNode; gain: GainNode } | null = null;
  private wanted = false;

  get on() {
    return this.wanted && this.context?.state === 'running';
  }

  /** Fetches the clips, so that they are there when Ko wakes. */
  load() {
    for (const [line, { file }] of Object.entries(files)) {
      if (this.data.has(line)) continue;
      const got = fetch(urls[`./assets/voice/${file}`]!).then((r) => (r.ok ? r.arrayBuffer() : null), () => null);
      this.data.set(line, got);
    }
  }

  /** Turns the sound on. Resolves once `first` can be heard. */
  async wake(first: string[]) {
    this.wanted = true;
    if (!this.context) {
      // Heard on an iPhone even when its ringer is off: it was asked for.
      const session = (navigator as { audioSession?: { type: string } }).audioSession;
      if (session) session.type = 'playback';
      this.context = new AudioContext();
    }
    const running = this.context.resume();
    this.load();
    const decoded = new Map([...this.data].map(([line, got]) => [line, this.decode(line, got)]));
    await Promise.all([running, ...first.map((l) => decoded.get(l))]);
  }

  private async decode(line: string, got: Promise<ArrayBuffer | null>) {
    if (this.ready.has(line)) return;
    const bytes = await got;
    if (!bytes) return void this.data.delete(line);
    // Decoding takes the bytes away, so it works on a copy.
    const sound = await this.context!.decodeAudioData(bytes.slice(0)).catch(() => null);
    if (sound) this.ready.set(line, sound);
  }

  off() {
    this.wanted = false;
    this.hush();
  }

  /** How long `line` takes to say, heard or not: the tour keeps the same time. */
  seconds(line: string): number {
    return files[line]?.seconds ?? line.length * 0.06;
  }

  say(line: string) {
    const buffer = this.ready.get(line);
    if (!this.on || !buffer) return;
    this.hush();
    const source = this.context!.createBufferSource();
    const gain = this.context!.createGain();
    source.buffer = buffer;
    source.connect(gain).connect(this.context!.destination);
    source.start();
    this.playing = { source, gain };
  }

  /** Stops mid-word, softly. */
  hush() {
    if (!this.playing || !this.context) return;
    const { source, gain } = this.playing;
    const now = this.context.currentTime;
    gain.gain.setTargetAtTime(0, now, 0.02);
    source.stop(now + 0.12);
    this.playing = null;
  }
}
