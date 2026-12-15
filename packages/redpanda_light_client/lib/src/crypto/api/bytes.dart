/// Constant-time byte comparison (no early exit on the first differing
/// byte), for MAC/secret comparisons. Different lengths compare unequal.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// Lexicographic unsigned byte comparison (like Java's
/// `Arrays.compareUnsigned`), used to sort verify keys for the TCP v23 HKDF
/// salt.
int compareUnsigned(List<int> a, List<int> b) {
  final minLength = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < minLength; i++) {
    final cmp = (a[i] & 0xff).compareTo(b[i] & 0xff);
    if (cmp != 0) return cmp;
  }
  return a.length.compareTo(b.length);
}
