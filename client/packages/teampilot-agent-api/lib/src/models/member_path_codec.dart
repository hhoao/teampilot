/// CLI-neutral encoding for member identifiers used as one path segment.
///
/// The replacement rules intentionally match the historical Claude roster
/// encoding so existing session and mail paths remain stable.
abstract final class MemberPathCodec {
  static const emptySegment = 'default';

  static String safeSegment(String value) {
    final safe = value.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '-').toLowerCase();
    return safe.isEmpty ? emptySegment : safe;
  }
}
