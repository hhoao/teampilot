import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/directory_sizer.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_path_rules.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_worker.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_worker_client.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';

import '../../support/in_memory_filesystem.dart';

const _toolIds = {'codex', 'opencode', 'claude', 'codebuddy'};

void _writeFile(String path, int bytes) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('x' * bytes);
}

Future<({int bytes, int log, int cache})> _measureInProcess(
  String sessionDir,
) async {
  final rule = const StoragePathRules(toolIds: _toolIds);
  var log = 0;
  var cache = 0;
  final measure = await const DirectorySizer().measure(
    LocalFilesystem(pathContext: p.context),
    sessionDir,
    onFile: (relativePath, bytes) {
      switch (rule.classify(relativePath)) {
        case StorageCategory.runtimeLogs:
          log += bytes;
        case StorageCategory.cliCaches:
          cache += bytes;
        case StorageCategory.oldSessions:
        case null:
          break;
      }
    },
  );
  return (bytes: measure.bytes, log: log, cache: cache);
}

StorageScanWorkerSession _session(String root, String id) =>
    StorageScanWorkerSession(
      workspaceId: 'w1',
      sessionId: id,
      dir: p.join(root, id),
    );

/// Builds the same two-session tree used by every worker test.
StorageScanWorkerStart _start(Directory temp, {int secondFiles = 2}) {
  _writeFile(p.join(temp.path, 's1', 'runtime', 'codex', 'logs', 'a.log'), 4);
  _writeFile(
    p.join(temp.path, 's1', 'runtime', 'opencode', 'cache', 'x.bin'),
    2,
  );
  _writeFile(p.join(temp.path, 's1', 'rewind', 'objects', 'p'), 5);
  _writeFile(p.join(temp.path, 's2', 'runtime', 'claude', 'logs', 'b.log'), 3);
  for (var i = 0; i < secondFiles; i++) {
    _writeFile(
      p.join(temp.path, 's2', 'runtime', 'codebuddy', 'cache', 'f$i'),
      1,
    );
  }
  return StorageScanWorkerStart(
    root: temp.path,
    toolIds: _toolIds.toList(),
    sessions: [_session(temp.path, 's1'), _session(temp.path, 's2')],
  );
}

class _FakeCatalog implements SessionCatalogPort {
  @override
  Future<List<Workspace>> loadWorkspaces() async => [
    Workspace(workspaceId: 'w1', display: 'w1', createdAt: 0),
  ];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      [
        AppSession(
          sessionId: 's1',
          workspaceId: 'w1',
          display: 's1',
          createdAt: 1000,
          updatedAt: 1000,
        ),
      ];

  @override
  Future<void> deleteSession(String sessionId) async {}
}

class _ThrowingLauncher implements WorkerLauncher {
  const _ThrowingLauncher();

  @override
  Future<WorkerHandle> spawn<TStart>({
    required String debugName,
    required WorkerMain<TStart> main,
    required TStart start,
  }) async {
    throw StateError('worker unavailable');
  }
}

void main() {
  group('StorageScanWorkerClient', () {
    test('measures each session then reports done', () async {
      final temp = Directory.systemTemp.createTempSync('storage_scan_worker');
      addTearDown(() => temp.deleteSync(recursive: true));
      final start = _start(temp);
      final client = StorageScanWorkerClient(
        launcher: const DirectWorkerLauncher(),
      );

      final events = await client.run(start).toList();
      final results = events.whereType<StorageScanWorkerResult>().toList();

      expect(results, hasLength(2));
      expect(events.last, isA<StorageScanWorkerDone>());
      expect(events.whereType<StorageScanWorkerDone>().single.errored, isFalse);
      for (final result in results) {
        final expected = await _measureInProcess(
          p.join(temp.path, result.sessionId),
        );
        expect(result.bytes, expected.bytes);
        expect(result.logBytes, expected.log);
        expect(result.cacheBytes, expected.cache);
      }
    });

    test('cancel after the first session stops before the second', () async {
      final temp = Directory.systemTemp.createTempSync('storage_scan_cancel');
      addTearDown(() => temp.deleteSync(recursive: true));
      // A large second session guarantees the cancel lands before it can be
      // reported as complete.
      final start = _start(temp, secondFiles: 200);
      final client = StorageScanWorkerClient(
        launcher: const DirectWorkerLauncher(),
      );
      final results = <StorageScanWorkerResult>[];
      final done = Completer<StorageScanWorkerDone>();
      var cancelSent = false;

      final subscription = client.run(start).listen((event) {
        if (event is StorageScanWorkerResult) {
          results.add(event);
          if (!cancelSent) {
            cancelSent = true;
            client.cancel();
          }
        } else if (event is StorageScanWorkerDone) {
          if (!done.isCompleted) done.complete(event);
        }
      });
      final doneEvent = await done.future;
      await subscription.cancel();

      expect(results, hasLength(1));
      expect(results.single.sessionId, 's1');
      expect(doneEvent.errored, isFalse);
    });
  });

  group('StorageScanService worker fallback', () {
    test('a launcher that throws leaves the port walk to finish', () async {
      final fs = InMemoryFilesystem();
      final storage = HomeStorage.forTesting(
        filesystem: fs,
        paths: const AppPaths('/root'),
      );
      await fs.writeString(
        '/root/workspace/workspaces/w1/sessions/s1/runtime/codex/logs/a.log',
        'aaaa',
      );
      await fs.writeString(
        '/root/workspace/workspaces/w1/sessions/s1/runtime/opencode/cache/x',
        'bb',
      );
      await fs.writeString(
        '/root/workspace/workspaces/w1/sessions/s1/session.json',
        '{}',
      );
      await fs.writeString(
        '/root/workspace/workspaces/w1/sessions/s1/rewind/objects/p',
        'ccccc',
      );
      final service = StorageScanService(
        storage: storage,
        catalog: _FakeCatalog(),
        isBusy: (_) => false,
        rules: const StoragePathRules(toolIds: _toolIds),
        workerClient: StorageScanWorkerClient(
          launcher: const _ThrowingLauncher(),
        ),
      );

      final usage = await service.scan();

      expect(usage.measurable, isTrue);
      expect(usage.sessionCount, 1);
      expect(usage.totalBytes, 4 + 2 + 2 + 5);
      expect(usage.runtimeLogBytes, 4);
      expect(usage.cliCacheBytes, 2);
    });
  });
}
