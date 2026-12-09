import 'dart:convert';
import 'dart:io';

import 'cli_tool_locator.dart';
import '../installer/latest_version_io.dart';

final _cliVersionToken = RegExp(
  r'(?:v)?(\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.]+)?)',
  caseSensitive: false,
);

/// Version token from a CLI `--version` banner (`2.2.2`, not the package name).
String? cliVersionToken(String raw) {
  return _cliVersionToken.firstMatch(raw.trim())?.group(1);
}

typedef HttpTextFetcher = Future<String?> Function(Uri uri);

/// Production HTTP fetcher: GET [uri], 2xx body as UTF-8, null on any error.
Future<String?> defaultHttpTextFetcher(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.userAgentHeader, 'teampilot');
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    return await response.transform(utf8.decoder).join();
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

class CliVersionProbe implements LatestVersionIo {
  CliVersionProbe({
    ProcessRunner runner = cliToolDefaultProcessRun,
    HttpTextFetcher httpText = defaultHttpTextFetcher,
    Duration npmTimeout = const Duration(seconds: 10),
    Duration httpTimeout = const Duration(seconds: 6),
  }) : _runner = runner,
       _httpText = httpText,
       _npmTimeout = npmTimeout,
       _httpTimeout = httpTimeout;

  final ProcessRunner _runner;
  final HttpTextFetcher _httpText;
  final Duration _npmTimeout;
  final Duration _httpTimeout;

  Future<String?> installed(String absolutePath) async {
    if (absolutePath.isEmpty) return null;
    if (!absolutePath.contains('/') && !absolutePath.contains(r'\')) {
      return null;
    }
    try {
      final result = await _runner(absolutePath, const ['--version']);
      if (result.exitCode != 0) return null;
      final line = _firstTrimmedNonEmptyLine(result.stdout);
      if (line == null) return null;
      return cliVersionToken(line) ?? line;
    } on Object {
      return null;
    }
  }

  @override
  Future<String?> npmView(String package) async {
    try {
      final result = await _runner('npm', [
        'view',
        package,
        'version',
      ]).timeout(_npmTimeout);
      if (result.exitCode != 0) return null;
      return _firstTrimmedNonEmptyLine(result.stdout);
    } on Object {
      return null;
    }
  }

  @override
  Future<String?> httpGetText(Uri uri) async {
    try {
      return await _httpText(uri).timeout(_httpTimeout);
    } on Object {
      return null;
    }
  }

  String? _firstTrimmedNonEmptyLine(Object? stdout) {
    final text = stdout?.toString() ?? '';
    for (final line in const LineSplitter().convert(text)) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }
}
