import 'dart:typed_data';

// Pickers may retain the original MIME label after compressing a photo.
// Match the declared upload type to its actual bytes; CF Meet validates both.
String photoMediaType(Uint8List bytes, String declared) {
  bool starts(List<int> signature) =>
      bytes.length >= signature.length &&
      List.generate(
        signature.length,
        (i) => bytes[i] == signature[i],
      ).every((v) => v);
  if (starts([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))
    return 'image/png';
  if (starts([0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (starts([0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (bytes.length >= 12) {
    final container = String.fromCharCodes(bytes.sublist(0, 4));
    final format = String.fromCharCodes(bytes.sublist(8, 12));
    if (container == 'RIFF' && format == 'WEBP') return 'image/webp';
    if (String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp' &&
        {'heic', 'heix', 'hevc', 'hevx', 'mif1', 'msf1'}.contains(format))
      return 'image/heic';
  }
  return declared == 'image/jpg' ? 'image/jpeg' : declared;
}
