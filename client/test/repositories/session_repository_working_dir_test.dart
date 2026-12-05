import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/in_memory_filesystem.dart';

void main() {
  test('createSession with workingDirectory overrides primaryPath', () async {
    final tmp = await Directory.systemTemp.createTemp('fs_session_repo_wd_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );
    final ws = await repo.createWorkspace([
      WorkspaceFolder(path: '/repo/main'),
    ]);
    final session = (await repo.createSession(
      ws.workspaceId,
      workingDirectory: '/repo/main/../wt/feat',
    )).session;
    // normalizeWorkspacePath collapses '..' → '/repo/wt/feat'
    expect(session.firstFolderPath, '/repo/wt/feat');
  });

  test(
    'createSession without workingDirectory keeps workspace.firstFolderPath',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_session_repo_wd_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );
      final ws = await repo.createWorkspace([
        WorkspaceFolder(path: '/repo/main'),
      ]);
      final session = (await repo.createSession(ws.workspaceId)).session;
      expect(session.firstFolderPath, '/repo/main');
    },
  );
}
