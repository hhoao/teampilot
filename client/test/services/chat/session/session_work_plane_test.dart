import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/storage/runtime_context.dart';

import '../../../support/in_memory_filesystem.dart';
import '../../../support/test_runtime_context.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';

/// P2: a session's work-plane context is resolved from its workspace folder
/// target. The lifecycle calls `workContextResolver(target)` with the target
/// encoded in `folders.first.targetId`.
void main() {
  test('local workspace resolves the local/home work context', () async {
    final resolved = <String>[];
    final home = testRuntimeContext('/home-root');
    final lifecycle = SessionLifecycleService(
      cliToolRegistry: AgentCatalog.instance,
      storageRootsResolver: () async => home,
      workContextResolver: (target) async {
        resolved.add(target.id);
        return home;
      },
      storage: fakeHomeStorage(),
    );
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      folders: const [
        WorkspaceFolder(path: '/proj'),
      ], // targetId defaults local
      createdAt: 1,
    );

    final ctx = await lifecycle.debugResolveWorkContext(session);
    expect(resolved, ['local']);
    expect(identical(ctx, home), isTrue);
  });

  test(
    'ssh workspace resolves forTarget(ssh); metadata stays on home',
    () async {
      final resolved = <String>[];
      final home = testRuntimeContext('/home-root');
      final remote = RuntimeContext(
        target: RuntimeTarget.ssh('p1', label: 'box'),
        filesystem: InMemoryFilesystem(),
        home: '/remote',
        cwd: '/remote',
        appDataRoot: '/remote/app',
        paths: home.paths, // not used here
      );
      final lifecycle = SessionLifecycleService(
        cliToolRegistry: AgentCatalog.instance,
        storageRootsResolver: () async => home,
        workContextResolver: (target) async {
          resolved.add(target.id);
          return target.kind == RuntimeKind.ssh ? remote : home;
        },
        storage: fakeHomeStorage(),
      );
      final session = AppSession(
        sessionId: 's2',
        workspaceId: 'w2',
        folders: const [WorkspaceFolder(path: '/proj', targetId: 'ssh:p1')],
        createdAt: 1,
      );

      final ctx = await lifecycle.debugResolveWorkContext(session);
      expect(resolved, ['ssh:p1']);
      expect(ctx.appDataRoot, '/remote/app'); // work-plane on the remote
    },
  );

  test(
    'destroyCliState on an ssh workspace cleans the work-plane, not home',
    () async {
      final resolved = <String>[];
      final home = testRuntimeContext('/home-root');
      final lifecycle = SessionLifecycleService(
        cliToolRegistry: AgentCatalog.instance,
        storageRootsResolver: () async => home,
        workContextResolver: (target) async {
          resolved.add(target.id);
          return target.kind == RuntimeKind.ssh
              ? RuntimeContext(
                  target: target,
                  filesystem: InMemoryFilesystem(),
                  home: '/remote',
                  cwd: '/remote',
                  appDataRoot: '/remote/app',
                  paths: home.paths,
                )
              : home;
        },
        storage: fakeHomeStorage(filesystem: InMemoryFilesystem()),
      );
      final session = AppSession(
        sessionId: 's3',
        workspaceId: 'w3',
        sessionTeam: 'team-x',
        cliTeamName: 'team-x-1',
        folders: const [WorkspaceFolder(path: '/proj', targetId: 'ssh:p1')],
        createdAt: 1,
      );

      await lifecycle.destroyCliState(
        workspaceId: 'w3',
        teamId: 'team-x',
        sessionId: 's3',
        session: session,
      );
      // The destroy path resolved the workspace's ssh target (not home).
      expect(resolved, ['ssh:p1']);
    },
  );
}
