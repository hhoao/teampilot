import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot_common/agent_id.dart';

import '../support/post_frame_test_harness.dart';
import '../support/in_memory_filesystem.dart';

class _FakeTerminalSession extends TerminalSession {
  _FakeTerminalSession({required super.executable})
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        fs: InMemoryFilesystem(),
      );

  @override
  bool get isRunning => false;

  @override
  void dispose() {}
}

Future<bool> _mcpEndpointAcceptsHttp(Uri endpoint, String sessionId) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(endpoint);
    req.headers.set('content-type', 'application/json');
    req.headers.set('X-Member', 'team-lead');
    req.headers.set('X-Session', sessionId);
    req.add(
      utf8.encode(
        jsonEncode({'jsonrpc': '2.0', 'id': 0, 'method': 'initialize'}),
      ),
    );
    final resp = await req.close();
    await resp.drain();
    return resp.statusCode == HttpStatus.ok;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  group('ChatCubit mixed team bus', () {
    late Directory tmp;
    late SessionRepository repo;
    late ChatCubit cubit;
    late PostFrameTestHarness postFrame;

    const team = TeamProfile(
      id: 'team-mixed',
      name: 'Mixed',
      teamMode: TeamMode.mixed,
      members: [
        TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
        TeamMemberConfig(id: 'worker-1', name: 'developer'),
      ],
    );

    setUp(() async {
      HttpOverrides.global = null;
      tmp = await Directory.systemTemp.createTemp('chat_team_bus_');
      repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      postFrame = PostFrameTestHarness();
      cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                _FakeTerminalSession(executable: executable),
        storage: testHomeStorage,
      );
    });

    tearDown(() async {
      await postFrame.flush();
      await drainPendingAsyncWork();
      await cubit.close();
      await drainPendingAsyncWork();
      await deleteTempDirBestEffort(tmp);
    });

    test('openSessionTab creates TeamBus and loopback MCP server', () async {
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/tmp'),
      ]);
      final session = (await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,

        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      )).session;

      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: session,
          team: team,
          member: team.members.first,
          repo: repo,
          connectImmediately: false,
        ),
      );
      // Bus install runs unawaited after staging and involves real loopback
      // binds; poll instead of a fixed drain so loaded CI cannot assert early.
      await waitUntil(
        () => cubit.hasTeamBusResources(session.sessionId),
        pump: drainPendingAsyncWork,
      );
      final endpoint = cubit.teammateBusMcpEndpointForSession(
        session.sessionId,
      );
      expect(endpoint, isNotNull);
      expect(
        await _mcpEndpointAcceptsHttp(endpoint!, session.sessionId),
        isTrue,
      );
    });

    test('two mixed sessions share the same gateway port', () async {
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/tmp'),
      ]);
      final sessionA = (await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,

        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      )).session;
      final sessionB = (await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,

        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      )).session;

      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: sessionA,
          team: team,
          member: team.members.first,
          repo: repo,
          connectImmediately: false,
        ),
      );
      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: sessionB,
          team: team,
          member: team.members.first,
          repo: repo,
          connectImmediately: false,
        ),
      );
      // Both bus installs are unawaited staging side effects; wait for the
      // gateway to register both sessions before asserting port sharing.
      await waitUntil(
        () =>
            cubit.teammateBusMcpEndpointForSession(sessionA.sessionId) !=
                null &&
            cubit.teammateBusMcpEndpointForSession(sessionB.sessionId) != null,
        pump: drainPendingAsyncWork,
      );

      final epA = cubit.teammateBusMcpEndpointForSession(sessionA.sessionId);
      final epB = cubit.teammateBusMcpEndpointForSession(sessionB.sessionId);
      expect(epA, isNotNull);
      expect(epB, isNotNull);
      expect(epA!.port, epB!.port);
    });

    test('closeTab stops MCP server and clears bus resources', () async {
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/tmp'),
      ]);
      final session = (await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,

        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      )).session;

      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: session,
          team: team,
          member: team.members.first,
          repo: repo,
          connectImmediately: false,
        ),
      );
      await waitUntil(
        () => cubit.teammateBusMcpEndpointForSession(session.sessionId) != null,
        pump: drainPendingAsyncWork,
      );
      final endpoint = cubit.teammateBusMcpEndpointForSession(
        session.sessionId,
      )!;
      expect(cubit.tabStore.openTabs.length, 1);

      cubit.closeSessionTab(session.sessionId);
      // closeSessionTab tears the bus down unawaited; poll for the release.
      await waitUntil(
        () => !cubit.hasTeamBusResources(session.sessionId),
        pump: drainPendingAsyncWork,
      );

      expect(cubit.hasTeamBusResources(session.sessionId), isFalse);
      expect(cubit.teammateBusMcpEndpointForSession(session.sessionId), isNull);
      expect(
        await _mcpEndpointAcceptsHttp(endpoint, session.sessionId),
        isFalse,
      );
    });
  });
}
