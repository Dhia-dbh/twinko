import 'dart:typed_data';

/// Turning a JPEG without touching its pixels: only the EXIF orientation tag
/// changes, which every viewer obeys.  Nothing is recompressed, and the date,
/// the place and the rest of the metadata stay as they are.

/// Replace [remove] bytes at [offset] with [insert].
typedef ByteEdit = ({int offset, int remove, Uint8List insert});

/// How much of the start of a file [turnLeft] needs: EXIF comes first and is
/// at most 64 KB, after a small JFIF header at most.
const orientationHead = 160 * 1024;

/// EXIF orientation after a quarter turn to the left, for each of 1 to 8.
/// 2, 4, 5 and 7 are mirrored, and stay so.
const _left = [0, 8, 5, 6, 7, 4, 1, 2, 3];

/// The orientation [turns] quarter turns to the left of [orientation].
int turnedLeft(int orientation, int turns) {
  var o = orientation >= 1 && orientation <= 8 ? orientation : 1;
  for (var i = 0; i < turns % 4; i++) {
    o = _left[o];
  }
  return o;
}

/// The edit that turns a JPEG [turns] quarter turns to the left, from the
/// first bytes of the file ([orientationHead] is enough).  Null when this is
/// not a JPEG, or its metadata cannot be changed safely.
ByteEdit? turnLeft(Uint8List head, int turns) {
  if (head.length < 4 || head[0] != 0xFF || head[1] != 0xD8) return null;
  final d = ByteData.sublistView(head);
  var insertAt = 2;
  var i = 2;
  while (i + 4 <= head.length) {
    if (head[i] != 0xFF) return null;
    final marker = head[i + 1];
    if (marker == 0xFF) {
      i++; // padding
      continue;
    }
    if (marker == 0xDA || marker == 0xD9) break; // the picture itself
    final length = d.getUint16(i + 2);
    final end = i + 2 + length;
    if (length < 2) return null;
    if (marker == 0xE0 && i == 2) insertAt = end; // JFIF goes first
    if (marker == 0xE1 && _isExif(head, i + 4)) {
      return end > head.length ? null : _inExif(head, i, end, turns);
    }
    i = end;
  }
  // No EXIF at all, as in photos sent through chats: add the smallest one.
  if (insertAt > head.length) return null;
  return (offset: insertAt, remove: 0, insert: _segment(_tiff(turnedLeft(1, turns))));
}

bool _isExif(Uint8List b, int at) =>
    at + 6 <= b.length &&
    b[at] == 0x45 && // "Exif", 0, 0
    b[at + 1] == 0x78 &&
    b[at + 2] == 0x69 &&
    b[at + 3] == 0x66 &&
    b[at + 4] == 0;

/// The edit inside the EXIF segment from [start] to [end].
ByteEdit? _inExif(Uint8List head, int start, int end, int turns) {
  final tiff = start + 10;
  if (tiff + 8 > end) return null;
  final Endian order;
  if (head[tiff] == 0x49 && head[tiff + 1] == 0x49) {
    order = Endian.little;
  } else if (head[tiff] == 0x4D && head[tiff + 1] == 0x4D) {
    order = Endian.big;
  } else {
    return null;
  }
  final d = ByteData.sublistView(head);
  final ifd = tiff + d.getUint32(tiff + 4, order);
  if (ifd + 2 > end) return null;
  final count = d.getUint16(ifd, order);
  final entries = ifd + 2;
  if (entries + count * 12 + 4 > end) return null;

  Uint8List short(int v) => (ByteData(2)..setUint16(0, v, order)).buffer.asUint8List();
  for (var n = 0; n < count; n++) {
    final e = entries + n * 12;
    if (d.getUint16(e, order) != 0x0112) continue;
    if (d.getUint16(e + 2, order) != 3) return null; // always a SHORT
    return (offset: e + 8, remove: 2, insert: short(turnedLeft(d.getUint16(e + 8, order), turns)));
  }

  // EXIF without the tag: everything in it is found by its distance from the
  // start, so nothing may move.  A copy of the directory with the tag added
  // goes at the end, and the header points there instead.
  final out = BytesBuilder(copy: false)..add(Uint8List.sublistView(head, tiff, end));
  if (out.length.isOdd) out.addByte(0);
  final at = out.length;
  final added = ByteData(12)
    ..setUint16(0, 0x0112, order)
    ..setUint16(2, 3, order)
    ..setUint32(4, 1, order)
    ..setUint16(8, turnedLeft(1, turns), order);
  // Entries are sorted by tag.
  var before = 0;
  while (before < count && d.getUint16(entries + before * 12, order) < 0x0112) {
    before++;
  }
  out
    ..add(short(count + 1))
    ..add(Uint8List.sublistView(head, entries, entries + before * 12))
    ..add(added.buffer.asUint8List())
    ..add(Uint8List.sublistView(head, entries + before * 12, entries + count * 12 + 4));
  final bytes = out.toBytes();
  if (bytes.length + 8 > 0xFFFF) return null;
  ByteData.sublistView(bytes).setUint32(4, at, order);
  return (offset: start, remove: end - start, insert: _segment(bytes));
}

/// A TIFF block holding the orientation and nothing else.
Uint8List _tiff(int orientation) {
  final d = ByteData(26)
    ..setUint16(0, 0x4D4D)
    ..setUint16(2, 42)
    ..setUint32(4, 8)
    ..setUint16(8, 1)
    ..setUint16(10, 0x0112)
    ..setUint16(12, 3)
    ..setUint32(14, 1)
    ..setUint16(18, orientation);
  return d.buffer.asUint8List();
}

/// [tiff] wrapped as a JPEG APP1 segment.
Uint8List _segment(Uint8List tiff) {
  final length = tiff.length + 8;
  return Uint8List.fromList([0xFF, 0xE1, length >> 8, length & 0xFF, 0x45, 0x78, 0x69, 0x66, 0, 0, ...tiff]);
}
