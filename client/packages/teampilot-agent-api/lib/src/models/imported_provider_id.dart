/// Normalizes a provider id imported from a foreign CLI config.
String sanitizeImportedProviderId(String value) {
  final id = value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return id;
}
