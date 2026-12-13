import 'dart:typed_data';
import 'dart:ui' as ui;

/// A decoded, model-ready image.
class PreparedImage {
  PreparedImage(this.chw, this.dhash, this.width, this.height);

  /// size*size*3 floats, channel-first, normalised.
  final Float32List chw;
  final int dhash;

  /// Dimensions of the encoded source image.
  final int width, height;
}

/// Decodes [encoded] (JPEG/PNG/WebP/...) straight to a small size with the
/// engine's native codecs, then centre-crops to [size] and normalises.
/// Returns null for formats the platform can't decode.
Future<PreparedImage?> prepareImage(
  Uint8List encoded, {
  required int size,
  required List<double> mean,
  required List<double> std,
}) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(encoded);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w0 = descriptor.width, h0 = descriptor.height;
    final scale = size / (w0 < h0 ? w0 : h0);
    final tw = (w0 * scale).round().clamp(size, 1 << 14), th = (h0 * scale).round().clamp(size, 1 << 14);
    codec = await descriptor.instantiateCodec(targetWidth: tw, targetHeight: th);
    image = (await codec.getNextFrame()).image;
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    return PreparedImage(
      _toChw(rgba, image.width, image.height, size, mean, std),
      dhashRgba(rgba, image.width, image.height),
      w0,
      h0,
    );
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

Float32List _toChw(Uint8List rgba, int w, int h, int size, List<double> mean, List<double> std) {
  final out = Float32List(3 * size * size);
  final left = (w - size) ~/ 2, top = (h - size) ~/ 2;
  final plane = size * size;
  final m0 = mean[0] * 255, m1 = mean[1] * 255, m2 = mean[2] * 255;
  final s0 = 1 / (std[0] * 255), s1 = 1 / (std[1] * 255), s2 = 1 / (std[2] * 255);
  for (var y = 0; y < size; y++) {
    var src = ((top + y) * w + left) * 4;
    var dst = y * size;
    for (var x = 0; x < size; x++, src += 4, dst++) {
      out[dst] = (rgba[src] - m0) * s0;
      out[plane + dst] = (rgba[src + 1] - m1) * s1;
      out[2 * plane + dst] = (rgba[src + 2] - m2) * s2;
    }
  }
  return out;
}

/// 64-bit difference hash: downsample the luminance to 9x8 by box averaging,
/// then one bit per horizontal neighbour comparison.
int dhashRgba(Uint8List rgba, int w, int h) {
  final cells = Float64List(9 * 8);
  for (var cy = 0; cy < 8; cy++) {
    final y0 = cy * h ~/ 8, y1 = (cy + 1) * h ~/ 8;
    for (var cx = 0; cx < 9; cx++) {
      final x0 = cx * w ~/ 9, x1 = (cx + 1) * w ~/ 9;
      var sum = 0.0;
      // Sample a 4x4 lattice per cell; plenty for a 64-bit hash.
      for (var sy = 0; sy < 4; sy++) {
        final y = y0 + (y1 - y0) * sy ~/ 4;
        for (var sx = 0; sx < 4; sx++) {
          final i = (y * w + x0 + (x1 - x0) * sx ~/ 4) * 4;
          sum += 0.299 * rgba[i] + 0.587 * rgba[i + 1] + 0.114 * rgba[i + 2];
        }
      }
      cells[cy * 9 + cx] = sum;
    }
  }
  var hash = 0;
  for (var cy = 0; cy < 8; cy++) {
    for (var cx = 0; cx < 8; cx++) {
      hash = (hash << 1) | (cells[cy * 9 + cx + 1] > cells[cy * 9 + cx] ? 1 : 0);
    }
  }
  return hash;
}
