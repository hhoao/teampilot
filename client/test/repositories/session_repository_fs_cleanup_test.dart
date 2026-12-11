import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/session_repository_fs.dart';

import '../support/in_memory_filesystem.dart';

void main() {
  late InMemoryFilesystem fs;
  late SessionRepositoryFs repository;

  setUp(() {
    fs = InMemoryFilesystem();
    repository = SessionRepositoryFs(teampilotRoot: '/tp', fs: fs);
  });

  test(
    'delete session runs injected cleanup before removing the tree',
    () async {
      final events = <String>[];
      final sessionDir = repository.sessionDir('ws', 'session');
      await fs.ensureDir(sessionDir);
      repository = SessionRepositoryFs(
        teampilotRoot: '/tp',
        fs: fs,
        cleanupCapabilities: [
          _RecordingCleanup((context) async {
            expect(context.kind, SessionCleanupKind.session);
            expect(context.workspaceId, 'ws');
            expect(context.sessionId, 'session');
            expect(context.scanRoot, sessionDir);
            expect((await fs.stat(sessionDir)).exists, isTrue);
            events.add('cleanup');
          }),
        ],
      );

      await repository.deleteSessionDir('ws', 'session');

      expect(events, ['cleanup']);
      expect((await fs.stat(sessionDir)).exists, isFalse);
    },
  );

  test(
    'a failing cleanup does not block other capabilities or deletion',
    () async {
      final events = <String>[];
      final workspaceDir = repository.workspaceDir('ws');
      await fs.ensureDir(workspaceDir);
      repository = SessionRepositoryFs(
        teampilotRoot: '/tp',
        fs: fs,
        cleanupCapabilities: [
          _RecordingCleanup((_) async => throw StateError('cleanup failed')),
          _RecordingCleanup((context) async {
            expect(context.kind, SessionCleanupKind.workspace);
            expect((await fs.stat(workspaceDir)).exists, isTrue);
            events.add('second');
          }),
        ],
      );

      await repository.deleteWorkspaceDir('ws');

      expect(events, ['second']);
      expect((await fs.stat(workspaceDir)).exists, isFalse);
    },
  );

  test(
    'a cleanup that guards tree deletion stops deletion after failure',
    () async {
      final events = <String>[];
      final sessionDir = repository.sessionDir('ws', 'session');
      await fs.ensureDir(sessionDir);
      repository = SessionRepositoryFs(
        teampilotRoot: '/tp',
        fs: fs,
        cleanupCapabilities: [
          _RecordingCleanup(
            (_) async => throw StateError('junction cleanup failed'),
            preventsTreeDeletionOnFailure: true,
          ),
          _RecordingCleanup((_) async => events.add('second')),
        ],
      );

      await repository.deleteSessionDir('ws', 'session');

      expect(events, ['second']);
      expect((await fs.stat(sessionDir)).exists, isTrue);
    },
  );

  test(
    'delete still removes the tree when filesystem deletion fails',
    () async {
      final failingFs = _FailingDeleteFilesystem();
      final failingRepository = SessionRepositoryFs(
        teampilotRoot: '/tp',
        fs: failingFs,
      );

      await expectLater(
        failingRepository.deleteSessionDir('ws', 'session'),
        completes,
      );
      expect(failingFs.attempted, repository.sessionDir('ws', 'session'));
    },
  );
}

final class _RecordingCleanup implements SessionCleanupCapability {
  const _RecordingCleanup(
    this.onCleanup, {
    this.preventsTreeDeletionOnFailure = false,
  });

  final Future<void> Function(SessionCleanupContext) onCleanup;

  @override
  final bool preventsTreeDeletionOnFailure;

  @override
  List<String> get disposableLogPaths => const [];

  @override
  List<String> get disposableCachePaths => const [];

  @override
  List<String> get protectedRuntimePaths => const [];

  @override
  Future<void> cleanup(SessionCleanupContext context) => onCleanup(context);
}

final class _FailingDeleteFilesystem extends InMemoryFilesystem {
  String? attempted;

  @override
  Future<void> removeRecursive(String path) async {
    attempted = path;
    throw const FileSystemException('delete failed');
  }
}
