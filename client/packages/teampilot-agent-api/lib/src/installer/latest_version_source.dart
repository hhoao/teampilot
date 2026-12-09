import 'dart:convert';

import 'latest_version_io.dart';

/// Declarative source of a CLI's vendor-published latest version.
abstract interface class LatestVersionSource {
  Future<String?> latestVersion(LatestVersionIo io);
}

/// Global npm package, resolved with `npm view <package> version`.
final class NpmLatestVersionSource implements LatestVersionSource {
  const NpmLatestVersionSource(this.package);

  final String package;

  @override
  Future<String?> latestVersion(LatestVersionIo io) => io.npmView(package);
}

/// Vendor HTTP endpoint.
final class HttpLatestVersionSource implements LatestVersionSource {
  const HttpLatestVersionSource(this.uri, {this.jsonField});

  final Uri uri;

  /// Dotted JSON path (e.g. `version`, `release.version`). Null means the body
  /// is plain text and the first non-empty line is the version. Only string
  /// and number leaves are accepted; anything else yields null.
  final String? jsonField;

  @override
  Future<String?> latestVersion(LatestVersionIo io) async {
    final body = await io.httpGetText(uri);
    if (body == null) return null;
    if (jsonField == null) return _firstLine(body);
    return _jsonField(body, jsonField!);
  }

  static String? _firstLine(String body) {
    for (final line in const LineSplitter().convert(body)) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  static String? _jsonField(String body, String path) {
    try {
      Object? node = jsonDecode(body);
      for (final part in path.split('.')) {
        if (node is! Map<String, dynamic>) return null;
        node = node[part];
      }
      final text = switch (node) {
        final String value => value.trim(),
        final num value => value.toString(),
        _ => '',
      };
      return text.isEmpty ? null : text;
    } on FormatException {
      return null;
    }
  }
}

/// Constant version (registry-pinned or embedded adapters).
final class FixedLatestVersionSource implements LatestVersionSource {
  const FixedLatestVersionSource(this.version);

  final String version;

  @override
  Future<String?> latestVersion(LatestVersionIo io) async => version;
}

typedef LatestVersionLoader = Future<String?> Function();

/// Source backed by an in-process registry or other async lookup.
final class DelegateLatestVersionSource implements LatestVersionSource {
  const DelegateLatestVersionSource(this.load);

  final LatestVersionLoader load;

  @override
  Future<String?> latestVersion(LatestVersionIo io) => load();
}

/// First non-empty result from [sources].
final class CascadeLatestVersionSource implements LatestVersionSource {
  const CascadeLatestVersionSource(this.sources);

  final List<LatestVersionSource> sources;

  @override
  Future<String?> latestVersion(LatestVersionIo io) async {
    for (final source in sources) {
      final value = await source.latestVersion(io);
      if (value != null && value.trim().isNotEmpty) return value;
    }
    return null;
  }
}
