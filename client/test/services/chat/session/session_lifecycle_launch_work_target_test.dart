import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';

void main() {
  test('launchWorkTarget rewrites folder local when home is ssh', () {
    final home = RuntimeTarget.ssh('p1', label: 'box');
    final lifecycle = SessionLifecycleService(
      cliToolRegistry: AgentCatalog.instance,
      homeTarget: () => home,
      storage: fakeHomeStorage(),
    );
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      folders: const [
        WorkspaceFolder(path: '/repo'),
      ], // targetId defaults to local
      createdAt: 1,
    );
    final ctx = WorkspaceLaunchContext(
      session: session,
      workspace: Workspace(
        workspaceId: 'w1',
        folders: session.folders,
        createdAt: 1,
      ),
      usesPosixPaths: false,
    );
    final target = lifecycle.launchWorkTarget(ctx);
    expect(target.kind, RuntimeKind.ssh);
    expect(target.id, 'ssh:p1');
  });
}
