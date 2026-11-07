import 'dart:typed_data';

/// A PNG's width and height from its IHDR, without decoding; null if the
/// bytes aren't a PNG.
(int, int)? pngSize(Uint8List b) {
  const sig = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (b.length < 24) return null;
  for (var i = 0; i < 8; i++) {
    if (b[i] != sig[i]) return null;
  }
  if (String.fromCharCodes(b.sublist(12, 16)) != 'IHDR') return null;
  final d = ByteData.sublistView(b);
  return (d.getUint32(16), d.getUint32(20));
}
