import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/chat/launch/session/session_launch_readiness.dart';
import '../../../support/in_memory_filesystem.dart';

void main() {
  group('ensureSessionLaunchReady', () {
    test(
      'returns in-memory session for remote workspace without disk reload',
      () async {
        final tmp = await Directory.systemTemp.createTemp('launch_ready_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: fakeHomeStorage(),
        );
        final workspace = await repo.createWorkspace([
          const WorkspaceFolder(path: '/remote/project', targetId: 'ssh:host'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
        )).session;

        final result = await ensureSessionLaunchReady(
          workspace: workspace,
          session: session,
          team: const TeamProfile(
            id: 'team-a',
            name: 'A',
            members: [TeamMemberConfig(id: 'team-lead', name: 'team-lead')],
          ),
          repository: repo,
        );

        expect(result, session);
      },
    );
  });
}
