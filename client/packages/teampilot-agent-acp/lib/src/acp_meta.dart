// Readers for the raw ACP `_meta` extension maps.
//
// ACP splices vendor data into an untrusted raw map under `_meta`. Those maps
// are meant to stay at the seat-channel boundary, so the event decoder must not
// handle them directly; it reaches the few keys it needs through these typed
// readers instead.

/// Returns `meta[key]` as text via `toString`, or null when absent.
///
/// Used for keys whose value may not be a [String] (for example a numeric
/// credit multiplier) and where stringified output is acceptable.
String? acpMetaText(Object? meta, String key) {
  if (meta is! Map) return null;
  return meta[key]?.toString();
}

/// Returns `meta[key]` only when it is a [String], or null otherwise.
String? acpMetaString(Object? meta, String key) {
  if (meta is! Map) return null;
  final value = meta[key];
  return value is String ? value : null;
}

/// Returns `meta[key][childKey]` only when both are maps and the leaf is a
/// [String], or null otherwise.
String? acpMetaNestedString(Object? meta, String key, String childKey) {
  if (meta is! Map) return null;
  final nested = meta[key];
  if (nested is! Map) return null;
  final value = nested[childKey];
  return value is String ? value : null;
}
