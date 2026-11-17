import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/cli/registry/built_in_cli_tools.dart';
import 'package:teampilot/services/cli/registry/cli_bootstrap.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_session_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/noop_cli_session_capability.dart';
import 'package:teampilot/services/cli/registry/cli_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_definition.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';

import '../../support/post_frame_test_harness.dart';
import '../../support/in_memory_filesystem.dart';

final class _DenyGateLifecycle extends NoopCliSessionCapability {
  var initializeCalls = 0;

  @override
  Future<CliSessionInitResult> initialize(
    CliSessionInitContext ctx, {
    CliSessionPhase targetPhase = CliSessionPhase.ready,
  }) async {
    initializeCalls++;
    return const CliSessionInitResult();
  }

  @override
  CliSessionGateDecision gateConnect(CliSessionGateContext ctx) =>
      const CliSessionGateDecision(allowed: false, reason: 'test-deny');
}

class _ToolWithExtraCapability implements CliToolDefinition {
  const _ToolWithExtraCapability(this._inner, this._extra);

  final CliToolDefinition _inner;
  final CliCapability _extra;

  @override
  AgentIdentityRef get id => _inner.id;

  @override
  bool get isLaunchSupported => _inner.isLaunchSupported;

  @override
  Iterable<CliCapability> get capabilities => [
    for (final cap in _inner.capabilities)
      if (cap is! CliSessionCapability) cap,
    _extra,
  ];
}

CliToolRegistry _registryWithLifecycle(
  AgentIdentityRef cli,
  CliSessionCapability lifecycle,
) {
  final registry = CliToolRegistry();
  registerBuiltInCliTools(
    registry,
    bootstrap: CliBootstrap(const {}, storage: testHomeStorage),
  );
  final inner = registry.tryGet(cli);
  expect(inner, isNotNull);
  registry.register(_ToolWithExtraCapability(inner!, lifecycle));
  return registry;
}

class _SpyTerminalSession extends TerminalSession {
  _SpyTerminalSession({required super.executable})
    : super(fs: InMemoryFilesystem());

  var connectCalls = 0;

  @override
  bool get isRunning => false;

  @override
  void connect({
    required String workingDirectory,
    List<String> additionalDirectories = const [],
    String? fixedSessionId,
    String? resumeSessionId,
    shellLaunch,
    Map<String, String>? extraEnvironment,
    void Function()? onProcessStarted,
    void Function(String message)? onProcessFailed,
    void Function()? onProcessExited,
    void Function(String line)? onFirstUserLineSubmitted,
    void Function(String line)? onEveryUserLineSubmitted,
    busUserInputRouting,
    String? executableOverride,
    observation,
  }) {
    connectCalls++;
  }

  @override
  void dispose() {}
}

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  group('SessionLaunchService lifecycle gate', () {
    late Directory tmp;
    late SessionRepository repo;
    late _DenyGateLifecycle denyLifecycle;
    late ChatCubit cubit;
    late PostFrameTestHarness postFrame;
    final shells = <_SpyTerminalSession>[];

    const team = TeamProfile(
      id: 'team-gate',
      name: 'Gate Team',
      cli: AgentId('claude'),
      teamMode: TeamMode.mixed,
      members: [TeamMemberConfig(id: 'team-lead', name: 'Team Lead')],
    );

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('launch_lifecycle_gate_');
      repo = SessionRepository(rootDir: tmp.path, storage: testHomeStorage);
      denyLifecycle = _DenyGateLifecycle();
      postFrame = PostFrameTestHarness();
      shells.clear();
      cubit = ChatCubit(
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        sessionRepository: repo,
        lifecycleService: SessionLifecycleService(
          cliToolRegistry: _registryWithLifecycle(
            const AgentId('claude'),
            denyLifecycle,
          ),
          storage: testHomeStorage,
        ),
        postFrameScheduler: postFrame.scheduler,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) {
              final shell = _SpyTerminalSession(executable: executable);
              shells.add(shell);
              return shell;
            },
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

    test('denied gate skips shell connect and surfaces launch error', () async {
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
      await cubit.loadWorkspaceData(repo);

      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: session,
          workspace: workspace,
          team: team,
          member: team.members.first,
          repo: repo,
          connectImmediately: false,
        ),
      );
      await drainPendingAsyncWork();

      await cubit.launchAllMembers(team, repo: repo);
      await postFrame.flush();
      await drainPendingAsyncWork();

      expect(denyLifecycle.initializeCalls, greaterThanOrEqualTo(1));
      expect(shells, isNotEmpty);
      expect(shells.first.connectCalls, 0);
      expect(cubit.isSessionConnecting(session.sessionId), isFalse);
      expect(cubit.tabStore.activeTabs.first.info.launchError, isNotNull);
    });
  });
}
