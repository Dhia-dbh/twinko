import exifr from 'exifr/dist/full.esm.mjs';

export interface Details {
  takenAt: number | null;
  lat: number | null;
  lon: number | null;
}

/** Date and place from EXIF, read as the desktop app reads them. */
export async function details(file: Blob | Uint8Array): Promise<Details> {
  const out: Details = { takenAt: null, lat: null, lon: null };
  try {
    const tags = await exifr.parse(file, {
      pick: ['DateTimeOriginal', 'ModifyDate', 'GPSLatitude', 'GPSLatitudeRef', 'GPSLongitude', 'GPSLongitudeRef'],
      reviveValues: false,
    });
    const m = /(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)/.exec(String(tags?.DateTimeOriginal ?? tags?.ModifyDate ?? ''));
    // Cameras whose clock was never set say 1970 or 0000.
    if (m && +m[1]! >= 1980) out.takenAt = +new Date(+m[1]!, +m[2]! - 1, +m[3]!, +m[4]!, +m[5]!, +m[6]!);
    if (Number.isFinite(tags?.latitude) && Number.isFinite(tags?.longitude) && (tags.latitude || tags.longitude)) {
      out.lat = tags.latitude;
      out.lon = tags.longitude;
    }
  } catch {
    // No EXIF, or a broken one: the photo is compared by its looks alone.
  }
  return out;
}
