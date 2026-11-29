import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/session_persist_params.dart';
import 'package:teampilot/models/session_continue_overrides.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  test(
    'createSession does not persist a landing permission override',
    () async {
      final tmp = await Directory.systemTemp.createTemp(
        'landing_permission_create_',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );
      final workspace = await repo.createWorkspace([
        const WorkspaceFolder(path: '/w'),
      ]);

      final params = SessionPersistParams(
        sessionTeamId: '',
        cli: const AgentId('claude'),
        continueOverrides: const SessionContinueOverrides(),
      );

      final session = (await repo.createSession(
        workspace.workspaceId,
        cli: params.cli,
        continueOverrides: params.continueOverrides,
      )).session;

      expect(session.continueOverrides.toJson(), isEmpty);
      expect(
        (await repo.loadSessions()).single.continueOverrides.toJson(),
        isEmpty,
      );
    },
  );
}
