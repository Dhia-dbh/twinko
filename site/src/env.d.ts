/// <reference types="vite/client" />
declare const __MODEL_BYTES__: Record<'mobile' | 'balanced', number>;
declare const __ENGINE_BYTES__: number;
declare module '*.onnx?url' {
  const url: string;
  export default url;
}
declare module '*.tsv?url' {
  const url: string;
  export default url;
}
declare module 'exifr/dist/full.esm.mjs' {
  const exifr: { parse(file: Blob | Uint8Array, options?: object): Promise<any> };
  export default exifr;
}
