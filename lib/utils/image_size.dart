import 'dart:typed_data';
import 'dart:ui' show Size;

/// Reads the displayed size of a JPEG, PNG, GIF or WebP from its header.
///
/// Synchronous and without decoding pixels, so a picked photo can take its
/// place in the note on the next frame. Returns null for anything it does not
/// recognise.
Size? imageSize(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  try {
    final size = _png(data) ?? _gif(data) ?? _webp(data) ?? _jpeg(data);
    return size == null || size.isEmpty ? null : size;
  } on RangeError {
    return null; // A cut-off file.
  }
}

bool _has(ByteData data, int at, String ascii) {
  if (at + ascii.length > data.lengthInBytes) return false;
  for (var i = 0; i < ascii.length; i++) {
    if (data.getUint8(at + i) != ascii.codeUnitAt(i)) return false;
  }
  return true;
}

Size _size(int width, int height) => Size(width.toDouble(), height.toDouble());

Size? _png(ByteData data) => _has(data, 1, 'PNG') && _has(data, 12, 'IHDR')
    ? _size(data.getUint32(16), data.getUint32(20))
    : null;

Size? _gif(ByteData data) => _has(data, 0, 'GIF8')
    ? _size(data.getUint16(6, Endian.little), data.getUint16(8, Endian.little))
    : null;

Size? _webp(ByteData data) {
  if (!_has(data, 0, 'RIFF') || !_has(data, 8, 'WEBP')) return null;
  int uint24(int at) =>
      data.getUint16(at, Endian.little) | data.getUint8(at + 2) << 16;
  if (_has(data, 12, 'VP8X')) return _size(uint24(24) + 1, uint24(27) + 1);
  if (_has(data, 12, 'VP8L')) {
    final bits = data.getUint32(21, Endian.little);
    return _size((bits & 0x3FFF) + 1, (bits >> 14 & 0x3FFF) + 1);
  }
  if (_has(data, 12, 'VP8 ')) {
    return _size(data.getUint16(26, Endian.little) & 0x3FFF,
        data.getUint16(28, Endian.little) & 0x3FFF);
  }
  return null;
}

Size? _jpeg(ByteData data) {
  if (data.lengthInBytes < 4 || data.getUint16(0) != 0xFFD8) return null;
  var turned = false;
  var at = 2;
  while (true) {
    if (data.getUint8(at) != 0xFF) return null;
    final marker = data.getUint8(at + 1);
    if (marker == 0xFF) {
      at++; // Padding between segments.
      continue;
    }
    final body = at + 4;
    if (marker == 0xE1 && _has(data, body, 'Exif')) {
      turned = _exifTurnsSideways(data, body + 6);
    }
    // The frame header, in any of its variants.
    if (marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC) {
      final height = data.getUint16(body + 1);
      final width = data.getUint16(body + 3);
      return turned ? _size(height, width) : _size(width, height);
    }
    if (marker == 0xDA || marker == 0xD9) return null;
    at += 2 + data.getUint16(at + 2);
  }
}

/// Phone cameras store portrait photos sideways with a note to turn them.
bool _exifTurnsSideways(ByteData data, int tiff) {
  final endian = _has(data, tiff, 'II') ? Endian.little : Endian.big;
  final directory = tiff + data.getUint32(tiff + 4, endian);
  final entries = data.getUint16(directory, endian);
  for (var i = 0; i < entries; i++) {
    final entry = directory + 2 + i * 12;
    if (data.getUint16(entry, endian) == 0x0112) {
      return data.getUint16(entry + 8, endian) >= 5;
    }
  }
  return false;
}
