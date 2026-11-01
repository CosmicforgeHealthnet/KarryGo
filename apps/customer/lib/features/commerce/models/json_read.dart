// Small, tolerant readers for vendor-service JSON. Missing or mistyped fields
// fall back to empty values instead of throwing, matching the other features.

String readString(Map<String, dynamic> json, String key) =>
    json[key]?.toString() ?? '';

String? readOptionalString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return null;
  final text = value.toString();
  return text.isEmpty ? null : text;
}

int readInt(Map<String, dynamic> json, String key) =>
    (json[key] as num?)?.toInt() ?? 0;

int? readOptionalInt(Map<String, dynamic> json, String key) =>
    (json[key] as num?)?.toInt();

double readDouble(Map<String, dynamic> json, String key) =>
    (json[key] as num?)?.toDouble() ?? 0;

bool readBool(Map<String, dynamic> json, String key) => json[key] == true;

DateTime? readTime(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) return null;
  return DateTime.tryParse(value)?.toLocal();
}

Map<String, dynamic> readMap(Map<String, dynamic> json, String key) {
  final value = json[key];
  return value is Map ? Map<String, dynamic>.from(value) : const {};
}

List<Map<String, dynamic>> readMaps(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList(growable: false);
}

List<String> readStrings(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! List) return const [];
  return value.map((item) => item.toString()).toList(growable: false);
}

/// Media for a catalogue entry. Resolved `image_urls` (commerce media paths or
/// https URLs) come first; raw `media_refs` remain as a fallback.
List<String> readMediaRefs(Map<String, dynamic> json) => [
  ...readStrings(json, 'image_urls'),
  ...readStrings(json, 'media_refs'),
];
