/// I/O port for latest-version lookups.
///
/// The host implements this (`CliVersionProbe`); agent packages only declare
/// *where* a version comes from via `LatestVersionSource`.
abstract interface class LatestVersionIo {
  /// Runs `npm view <package> version`.
  Future<String?> npmView(String package);

  /// GETs [uri] and returns the response body, or null on any failure.
  Future<String?> httpGetText(Uri uri);
}
