import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/managed_provider_usage_status_bar_preferences.dart';
import 'package:teampilot/models/provider_usage_snapshot.dart';
import 'package:teampilot/repositories/managed_provider_id_deletion_barrier.dart';
import 'package:teampilot/repositories/managed_provider_usage_repository.dart';
import 'package:teampilot/services/io/filesystem.dart';

import '../support/in_memory_filesystem.dart';

ProviderUsageSnapshot _snapshot(
  String providerId, {
  ProviderUsageStatus status = ProviderUsageStatus.ready,
  int? fetchedAt,
  int? staleAt,
  int schemaVersion = 1,
  Map<String, Object?> unknownFields = const {},
}) => ProviderUsageSnapshot(
  providerId: providerId,
  status: status,
  measures: [
    ProviderUsageMeasure(
      label: 'Balance',
      kind: ProviderUsageMeasureKind.balance,
      remaining: '12.50',
      unit: 'USD',
    ),
  ],
  fetchedAt: fetchedAt,
  staleAt: staleAt,
  schemaVersion: schemaVersion,
  unknownFields: unknownFields,
);

void main() {
  group('ManagedProviderUsageRepository', () {
    late InMemoryFilesystem fs;
    late ManagedProviderUsageRepository repo;
    const path = '/tp/providers/managed/usage-cache.json';

    setUp(() {
      fs = InMemoryFilesystem();
      repo = ManagedProviderUsageRepository(
        storage: fakeHomeStorage(filesystem: fs),
        fs: fs,
        cachePath: path,
      );
    });

    test('load returns an empty list when the cache file is missing', () async {
      expect(await repo.load(), isEmpty);
    });

    test(
      'save creates the parent directory and round-trips a snapshot',
      () async {
        final snapshot = _snapshot('p1', fetchedAt: 100);

        await repo.save(snapshot);

        expect(
          await fs.stat('/tp/providers/managed'),
          isA<FsStat>().having((stat) => stat.isDirectory, 'isDirectory', true),
        );
        expect(await fs.readString(path), contains('"p1"'));
        expect((await repo.load()).single, snapshot);
      },
    );

    test('saveIf skips the atomic write when the predicate is false', () async {
      await repo.save(_snapshot('p1', fetchedAt: 100));
      final before = await fs.readString(path);

      expect(
        await repo.saveIf(
          _snapshot('p2', fetchedAt: 200),
          shouldCommit: () => false,
        ),
        isFalse,
      );
      expect(await fs.readString(path), before);
      expect((await repo.load()).map((snapshot) => snapshot.providerId), [
        'p1',
      ]);
    });

    test('saveIf writes after the predicate allows the commit', () async {
      expect(
        await repo.saveIf(
          _snapshot('p1', fetchedAt: 100),
          shouldCommit: () => true,
        ),
        isTrue,
      );
      expect((await repo.load()).single.providerId, 'p1');
    });

    test('malformed top-level JSON does not make the cache throw', () async {
      await fs.writeString(path, '[]');

      expect(await repo.load(), isEmpty);
    });

    test('malformed snapshots are isolated from valid snapshots', () async {
      await fs.writeString(
        path,
        jsonEncode({
          'schemaVersion': 1,
          'snapshots': {
            'valid': _snapshot('valid').toJson(),
            'broken': {'providerId': 42, 'status': 'ready'},
          },
        }),
      );

      final snapshots = await repo.load();

      expect(snapshots.single.providerId, 'valid');
    });

    test(
      'expired cache is returned with preserved data instead of discarded',
      () async {
        final repo = ManagedProviderUsageRepository(
          storage: fakeHomeStorage(filesystem: fs),
          fs: fs,
          cachePath: path,
        );
        await repo.save(_snapshot('p1', fetchedAt: 100, staleAt: 200));

        final result = await repo.load();

        expect(result.single.status, ProviderUsageStatus.ready);
        expect(result.single.fetchedAt, 100);
        expect(result.single.staleAt, 200);
        expect(result.single.measures.single.remaining, '12.50');
      },
    );

    test('save preserves unknown top-level and snapshot fields', () async {
      await fs.writeString(
        path,
        jsonEncode({
          'schemaVersion': 1,
          'futureCacheFlag': 'keep',
          'snapshots': {
            'p1': {
              ..._snapshot('p1').toJson(),
              'futureSnapshotField': ['keep'],
            },
          },
        }),
      );

      await repo.save(_snapshot('p1', status: ProviderUsageStatus.stale));

      final raw = await fs.readString(path);
      final decoded = jsonDecode(raw!) as Map;
      expect(decoded['futureCacheFlag'], 'keep');
      expect((decoded['snapshots'] as Map)['p1']['futureSnapshotField'], [
        'keep',
      ]);
    });

    test('sanitizes secrets in document-level unknown fields', () async {
      await fs.writeString(
        path,
        jsonEncode({
          'schemaVersion': 1,
          'futureCache': {
            'apiKey': 'document-api-secret',
            'token': 'document-token-secret',
            'X-Api-Key': 'document-x-secret',
            'bearerValue': 'Bearer document-bearer-secret',
            'nested': {'token': 'nested-document-secret', 'safe': 'keep'},
          },
          'snapshots': {'p1': _snapshot('p1').toJson()},
        }),
      );

      await repo.save(_snapshot('p1', status: ProviderUsageStatus.stale));

      final decoded = jsonDecode(await fs.readString(path) ?? '') as Map;
      final futureCache = decoded['futureCache'] as Map;
      expect(jsonEncode(futureCache), isNot(contains('secret')));
      expect((futureCache['nested'] as Map)['safe'], 'keep');
      expect(futureCache.containsKey('apiKey'), isFalse);
      expect(futureCache.containsKey('token'), isFalse);
      expect(futureCache.containsKey('X-Api-Key'), isFalse);
    });

    test('save preserves unknown fields on individual measures', () async {
      final original = _snapshot('p1').toJson();
      original['measures'] = [
        {
          ...(original['measures'] as List).single as Map,
          'futureMeasureField': {'keep': true},
        },
      ];
      await fs.writeString(
        path,
        jsonEncode({
          'schemaVersion': 9,
          'snapshots': {'p1': original},
        }),
      );

      await repo.save(_snapshot('p1', status: ProviderUsageStatus.stale));

      final raw = await fs.readString(path);
      final snapshot = (jsonDecode(raw!) as Map)['snapshots']['p1'] as Map;
      expect((snapshot['measures'] as List).single['futureMeasureField'], {
        'keep': true,
      });
    });

    test('updating a valid snapshot preserves malformed raw entries', () async {
      await fs.writeString(
        path,
        jsonEncode({
          'schemaVersion': 1,
          'snapshots': {
            'valid': _snapshot('valid').toJson(),
            'broken': {'providerId': 42, 'status': 'ready'},
            'future-record': 'preserve me',
          },
        }),
      );

      await repo.save(_snapshot('valid', status: ProviderUsageStatus.stale));

      final snapshots =
          (jsonDecode(await fs.readString(path) ?? '') as Map)['snapshots']
              as Map;
      expect(snapshots['broken'], {'providerId': 42, 'status': 'ready'});
      expect(snapshots['future-record'], 'preserve me');
      expect((await repo.load()).single.status, ProviderUsageStatus.stale);
    });

    test('sanitizes secrets in preserved malformed snapshot records', () async {
      await fs.writeString(
        path,
        jsonEncode({
          'schemaVersion': 1,
          'snapshots': {
            'valid': _snapshot('valid').toJson(),
            ' p1 ': {
              'providerId': 42,
              'status': 'ready',
              'apiKey': 'api-secret',
              'token': 'token-secret',
              'X-Api-Key': 'x-api-secret',
              'bearerValue': 'Bearer bearer-secret',
              'nested': {'token': 'nested-token-secret', 'safe': 'keep'},
            },
          },
        }),
      );

      await repo.save(_snapshot('valid', status: ProviderUsageStatus.stale));

      final snapshots =
          (jsonDecode(await fs.readString(path) ?? '') as Map)['snapshots']
              as Map;
      final rawSnapshot = snapshots['p1'] as Map;
      expect(jsonEncode(rawSnapshot), isNot(contains('secret')));
      expect((rawSnapshot['nested'] as Map)['safe'], 'keep');
      expect(rawSnapshot.containsKey('apiKey'), isFalse);
      expect(rawSnapshot.containsKey('token'), isFalse);
      expect(rawSnapshot.containsKey('X-Api-Key'), isFalse);
    });

    test(
      'drops blank raw IDs and resolves raw IDs colliding with parsed IDs',
      () async {
        await fs.writeString(
          path,
          jsonEncode({
            'schemaVersion': 1,
            'snapshots': {
              'p1': _snapshot('p1').toJson(),
              ' p1 ': {'providerId': 42, 'status': 'ready'},
              '  ': {'token': 'blank-secret'},
            },
          }),
        );

        await repo.save(_snapshot('p1', status: ProviderUsageStatus.stale));

        final snapshots =
            (jsonDecode(await fs.readString(path) ?? '') as Map)['snapshots']
                as Map;
        expect(snapshots.keys, ['p1']);
        expect((await repo.load()).single.status, ProviderUsageStatus.stale);
      },
    );

    test(
      'delete removes a malformed snapshot by normalized provider ID',
      () async {
        await fs.writeString(
          path,
          jsonEncode({
            'schemaVersion': 1,
            'snapshots': {
              ' p1 ': {'providerId': 42, 'status': 'ready'},
              'p2': _snapshot('p2').toJson(),
            },
          }),
        );

        await repo.delete('p1');

        final snapshots =
            (jsonDecode(await fs.readString(path) ?? '') as Map)['snapshots']
                as Map;
        expect(snapshots.containsKey(' p1 '), isFalse);
        expect((await repo.load()).single.providerId, 'p2');
      },
    );

    test('preserves the existing top-level schema version on update', () async {
      await fs.writeString(
        path,
        jsonEncode({'schemaVersion': 9, 'snapshots': {}}),
      );

      await repo.save(_snapshot('p1'));

      final raw = await fs.readString(path);
      expect((jsonDecode(raw!) as Map)['schemaVersion'], 9);
    });

    test(
      'preserves the newer snapshot entity schema version on merge',
      () async {
        await repo.save(_snapshot('p1', schemaVersion: 4));

        await repo.save(
          _snapshot('p1', status: ProviderUsageStatus.stale, schemaVersion: 2),
        );
        var loaded = (await repo.load()).single;
        expect(loaded.schemaVersion, 4);

        await repo.save(_snapshot('p1', schemaVersion: 5));
        loaded = (await repo.load()).single;
        expect(loaded.schemaVersion, 5);
      },
    );

    test('normalizes snapshot IDs and never writes empty IDs', () async {
      await repo.save(_snapshot(' p1 '));
      await repo.save(_snapshot('p1'));
      await repo.save(_snapshot('  '));

      expect((await repo.load()).map((snapshot) => snapshot.providerId), [
        'p1',
      ]);
      final raw = await fs.readString(path);
      expect((jsonDecode(raw!) as Map)['snapshots'].keys, ['p1']);

      await repo.delete(' p1 ');
      expect(await repo.load(), isEmpty);
    });

    test('status bar preferences round-trip in provider order', () async {
      await repo.saveStatusBarPreferences(
        const ManagedProviderUsageStatusBarPreferences(
          providerCount: 2,
          providerIds: [' p2 ', '', 'p1', 'p2'],
        ),
      );

      final loaded = await repo.loadData();

      expect(loaded.snapshots, isEmpty);
      expect(loaded.statusBar.providerCount, 2);
      expect(loaded.statusBar.providerIds, ['p2', 'p1']);
    });

    test('malformed status bar preferences fall back to defaults', () async {
      await fs.writeString(
        path,
        jsonEncode({
          'snapshots': {},
          'statusBar': {'providerCount': 0, 'providerIds': 'invalid'},
        }),
      );

      final loaded = await repo.loadData();

      expect(loaded.statusBar.providerCount, 1);
      expect(loaded.statusBar.providerIds, isEmpty);
    });

    test('snapshot saves preserve status bar preferences', () async {
      await repo.saveStatusBarPreferences(
        const ManagedProviderUsageStatusBarPreferences(providerIds: ['p2']),
      );

      await repo.save(_snapshot('p1'));

      final loaded = await repo.loadData();
      expect(loaded.snapshots.single.providerId, 'p1');
      expect(loaded.statusBar.providerIds, ['p2']);
    });

    test('status bar save honors the commit predicate', () async {
      final before = await fs.readString(path);

      final saved = await repo.saveStatusBarPreferences(
        const ManagedProviderUsageStatusBarPreferences(providerIds: ['p1']),
        shouldCommit: () => false,
      );

      expect(saved, isFalse);
      expect(await fs.readString(path), before);
    });

    test('delete removes selected IDs even without a snapshot', () async {
      await repo.saveStatusBarPreferences(
        const ManagedProviderUsageStatusBarPreferences(
          providerCount: 2,
          providerIds: ['p1', 'p2'],
        ),
      );

      await repo.delete('p1');

      final loaded = await repo.loadData();
      expect(loaded.snapshots, isEmpty);
      expect(loaded.statusBar.providerCount, 2);
      expect(loaded.statusBar.providerIds, ['p2']);
    });

    test('status bar writes serialize before provider deletion', () async {
      final events = <String>[];
      final releaseStatusBar = Completer<void>();
      final barrier = ManagedProviderIdDeletionBarrier();
      final statusBarWrite =
          barrier.runStatusBarMutation(() async {
            events.add('status-start');
            await releaseStatusBar.future;
            events.add('status-end');
          });
      final deletion = barrier.runDeletion(
        ['p1'],
        () async {
          events.add('delete');
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(events, ['status-start']);

      releaseStatusBar.complete();
      await Future.wait([statusBarWrite, deletion]);

      expect(events, ['status-start', 'status-end', 'delete']);
    });

    test('clear resets status bar preferences', () async {
      await repo.saveStatusBarPreferences(
        const ManagedProviderUsageStatusBarPreferences(
          providerCount: 3,
          providerIds: ['p1'],
        ),
      );

      await repo.clear();

      final loaded = await repo.loadData();
      expect(loaded.statusBar.providerCount, 1);
      expect(loaded.statusBar.providerIds, isEmpty);
    });

    test(
      'concurrent saves from separate instances do not lose updates',
      () async {
        final storage = fakeHomeStorage(filesystem: fs);
        final first = ManagedProviderUsageRepository(
          storage: storage,
          fs: fs,
          cachePath: path,
        );
        final second = ManagedProviderUsageRepository(
          storage: storage,
          fs: fs,
          cachePath: path,
        );

        await Future.wait([
          first.save(_snapshot('p1')),
          second.save(_snapshot('p2')),
        ]);

        expect(
          (await repo.load()).map((snapshot) => snapshot.providerId).toSet(),
          {'p1', 'p2'},
        );
      },
    );

    test(
      'delete removes one provider snapshot and clear removes the rest',
      () async {
        await repo.save(_snapshot('p1'));
        await repo.save(_snapshot('p2'));

        await repo.delete('p1');
        expect((await repo.load()).map((snapshot) => snapshot.providerId), [
          'p2',
        ]);

        await repo.clear();
        expect(await repo.load(), isEmpty);
      },
    );

    test(
      'deleteMany removes all normalized provider IDs in one boundary',
      () async {
        await repo.save(_snapshot('p1'));
        await repo.save(_snapshot('p2'));

        await repo.deleteMany([' p1 ', 'p2']);

        expect(await repo.load(), isEmpty);
      },
    );
  });
}
