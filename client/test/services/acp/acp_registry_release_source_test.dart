import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot/services/acp/acp_registry_release_source.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';

String _registryBody({String version = '1.5.2'}) => jsonEncode({
  'version': '1.0.0',
  'agents': [
    {
      'id': 'antigravity-acp',
      'version': version,
      'distribution': {
        'binary': {
          'linux-x86_64': {
            'archive': 'https://example.test/linux.zip',
            'cmd': './agy_acp_server.par',
            'args': ['--uid='],
            'sha256': 'aa',
          },
        },
      },
    },
    {
      'id': 'gemini',
      'version': '0.72.0',
      'distribution': {
        'npx': {
          'package': '@google/gemini-cli@0.72.0',
          'args': ['--acp'],
        },
      },
    },
    {
      'id': 'uvx-only',
      'version': '1.0.0',
      'distribution': {
        'uvx': {'package': 'fast-agent-acp==1.0.0'},
      },
    },
  ],
});

void main() {
  late Directory root;
  late HomeStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('acp-registry-');
    storage = HomeStorage.forTesting(
      filesystem: LocalFilesystem(),
      paths: AppPaths(root.path),
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('parses binary and npm distributions, skips uvx', () async {
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async => http.Response(_registryBody(), 200)),
    );

    final agy = await source.releaseFor('antigravity-acp');
    expect(agy, isNotNull);
    expect(agy!.version, '1.5.2');
    expect(agy.binaryTargets['linux-x86_64']!.sha256, 'aa');

    final gemini = await source.releaseFor('gemini');
    expect(gemini!.npm!.package, '@google/gemini-cli@0.72.0');

    expect(await source.releaseFor('uvx-only'), isNull);
    expect(await source.releaseFor('missing'), isNull);
  });

  test('writes the cache and reuses it without a second request', () async {
    var calls = 0;
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async {
        calls++;
        return http.Response(_registryBody(), 200);
      }),
    );
    await source.releaseFor('antigravity-acp');
    expect(calls, 1);

    final cache = File('${root.path}/acp/registry-cache/registry.json');
    expect(cache.existsSync(), isTrue);

    final second = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async {
        calls++;
        return http.Response(_registryBody(), 200);
      }),
    );
    final cached = await second.releaseFor('antigravity-acp');
    expect(cached!.version, '1.5.2');
    expect(calls, 1, reason: 'fresh disk cache must not hit the network');
  });

  test('falls back to a stale cache when the network fails', () async {
    final now = DateTime.utc(2026, 12, 3, 12);
    await AcpRegistryReleaseSource(
      storage: storage,
      clock: () => now,
      httpClient: MockClient((_) async => http.Response(_registryBody(), 200)),
    ).releaseFor('antigravity-acp');

    final later = now.add(const Duration(hours: 5));
    final source = AcpRegistryReleaseSource(
      storage: storage,
      clock: () => later,
      httpClient: MockClient((_) async => http.Response('nope', 500)),
    );

    final release = await source.releaseFor('antigravity-acp');
    expect(release, isNotNull);
    expect(release!.version, '1.5.2');
  });

  test('returns null with no cache and a failing network', () async {
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async => http.Response('nope', 404)),
    );
    expect(await source.releaseFor('antigravity-acp'), isNull);
  });

  test('rejects a schema it does not understand', () async {
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient(
        (_) async =>
            http.Response(jsonEncode({'version': '2.0.0', 'agents': []}), 200),
      ),
    );
    expect(await source.releaseFor('antigravity-acp'), isNull);
  });

  test('dedupes concurrent lookups into one request', () async {
    var calls = 0;
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return http.Response(_registryBody(), 200);
      }),
    );
    await Future.wait([
      source.releaseFor('antigravity-acp'),
      source.releaseFor('gemini'),
      source.releaseFor('antigravity-acp'),
    ]);
    expect(calls, 1);
  });

  test(
    'backs off after a failed refresh instead of retrying each lookup',
    () async {
      var now = DateTime.utc(2026, 12, 3, 12);
      var calls = 0;
      final source = AcpRegistryReleaseSource(
        storage: storage,
        clock: () => now,
        httpClient: MockClient((_) async {
          calls++;
          return http.Response('nope', 502);
        }),
      );

      expect(await source.releaseFor('antigravity-acp'), isNull);
      expect(calls, 1);

      now = now.add(const Duration(minutes: 1));
      expect(await source.releaseFor('antigravity-acp'), isNull);
      expect(await source.releaseFor('gemini'), isNull);
      expect(
        calls,
        1,
        reason: 'lookups inside the backoff window must not retry',
      );
    },
  );

  test('retries once the failure backoff elapses', () async {
    var now = DateTime.utc(2026, 12, 3, 12);
    var calls = 0;
    final source = AcpRegistryReleaseSource(
      storage: storage,
      clock: () => now,
      httpClient: MockClient((_) async {
        calls++;
        return calls == 1
            ? http.Response('nope', 502)
            : http.Response(_registryBody(), 200);
      }),
    );

    expect(await source.releaseFor('antigravity-acp'), isNull);
    expect(calls, 1);

    now = now.add(const Duration(minutes: 6));
    final release = await source.releaseFor('antigravity-acp');
    expect(calls, 2);
    expect(release!.version, '1.5.2');
  });

  test('ignores a corrupt cache file and refetches', () async {
    final cacheDir = Directory('${root.path}/acp/registry-cache');
    await cacheDir.create(recursive: true);
    await File('${cacheDir.path}/registry.json').writeAsString('{not json');

    var calls = 0;
    final source = AcpRegistryReleaseSource(
      storage: storage,
      httpClient: MockClient((_) async {
        calls++;
        return http.Response(_registryBody(), 200);
      }),
    );

    final release = await source.releaseFor('antigravity-acp');
    expect(calls, 1);
    expect(release!.version, '1.5.2');
  });

  test(
    'serves a stale cache immediately and refreshes behind the caller',
    () async {
      final now = DateTime.utc(2026, 12, 3, 12);
      await AcpRegistryReleaseSource(
        storage: storage,
        clock: () => now,
        httpClient: MockClient(
          (_) async => http.Response(_registryBody(), 200),
        ),
      ).releaseFor('antigravity-acp');

      final refresh = Completer<http.Response>();
      var calls = 0;
      final source = AcpRegistryReleaseSource(
        storage: storage,
        clock: () => now.add(const Duration(hours: 5)),
        httpClient: MockClient((_) {
          calls++;
          return refresh.future;
        }),
      );

      // The refresh never completes until the completer below, so the fact that
      // this await returns at all proves the stale answer did not wait for it.
      final stale = await source.releaseFor('antigravity-acp');
      expect(stale!.version, '1.5.2');

      await pumpEventQueue();
      expect(calls, 1, reason: 'a stale cache must kick off a refresh');

      refresh.complete(http.Response(_registryBody(version: '1.6.0'), 200));
      await pumpEventQueue();

      final fresh = await source.releaseFor('antigravity-acp');
      expect(fresh!.version, '1.6.0');

      // The refresh writes the cache behind the caller. Wait for that write to
      // land, or tearDown can delete the directory while the write recreates a
      // file inside it (ENOTEMPTY).
      final cache = File('${root.path}/acp/registry-cache/registry.json');
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      var written = '';
      while (DateTime.now().isBefore(deadline)) {
        written = await cache.exists() ? await cache.readAsString() : '';
        if (written.contains('1.6.0')) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(written, contains('1.6.0'));
    },
  );
}
