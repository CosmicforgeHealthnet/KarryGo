/// A visible address must contain a place or street name, not only a pin or number.
bool isReadableAddress(String address) {
  final value = address.trim();
  if (const {
    'current location',
    'my location',
    'selected location',
  }.contains(value.toLowerCase())) {
    return false;
  }
  return RegExp(r'\p{L}', unicode: true).allMatches(value).length >= 3;
}
