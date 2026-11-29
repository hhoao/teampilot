import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';

import '../../support/post_frame_test_harness.dart';
import '../../support/in_memory_filesystem.dart';
import '../../support/test_agent_catalog.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';
import 'package:teampilot/services/chat/team_bus/bus_user_line_capture.dart';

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

AgentCapabilityCatalog _registryWithLifecycle(
  AgentId cli,
  CliSessionCapability lifecycle,
) {
  final registry = TestAgentCatalog();
  registerBuiltInCliTools(
    registry,
    bootstrap: CliBootstrap(const {}, storage: testHomeStorage),
  );
  final existing = registry.capabilitiesOf<AgentCapability>(cli).toList();
  expect(existing, isNotEmpty);
  registry.registerCapabilities(cli, [
    for (final cap in existing)
      if (cap is! CliSessionCapability) cap,
    lifecycle,
  ]);
  return registry;
}

class _SpyTerminalSession extends TerminalSession {
  _SpyTerminalSession({required super.executable})
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        fs: InMemoryFilesystem(),
      );

  var connectCalls = 0;

  @override
  bool get isRunning => false;

  @override
  void connect({
    required String workingDirectory,
    TuiLaunchCommand? launchCommand,
    Map<String, String>? extraEnvironment,
    void Function()? onProcessStarted,
    void Function(String message)? onProcessFailed,
    void Function()? onProcessExited,
    void Function(String line)? onFirstUserLineSubmitted,
    void Function(String line)? onEveryUserLineSubmitted,
    BusUserInputRouting? busUserInputRouting,
    String? executableOverride,
    TerminalObservationAttach? observation,
  }) {
    connectCalls++;
  }

  @override
  void dispose() {}
}

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());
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
      repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      denyLifecycle = _DenyGateLifecycle();
      final registry = _registryWithLifecycle(
        const AgentId('claude'),
        denyLifecycle,
      );
      postFrame = PostFrameTestHarness();
      shells.clear();
      cubit = ChatCubit(
        cliToolRegistry: registry,
        executionCapabilities: registry.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        sessionRepository: repo,
        lifecycleService: SessionLifecycleService(
          cliToolRegistry: registry,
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
