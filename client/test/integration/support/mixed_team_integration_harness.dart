import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:mock_model_gateway/core/turns.dart';
import 'package:mock_model_gateway/scenarios/ping_pong_mixed_claude.dart';
import 'package:mock_model_gateway/scenarios/task_dispatch_mixed_claude.dart';
import 'package:mock_model_gateway/server.dart';
import 'package:mock_model_gateway/wire/anthropic_messages_adapter.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/chat/launch/launch_factory.dart';
import 'package:teampilot/services/chat/launch/staging/session_runtime_plan_builder.dart';
import 'package:teampilot/services/expert_hub/expert_capability_resolver.dart';
import 'package:teampilot/services/expert_hub/local_expert_store.dart';
import 'package:teampilot/repositories/workspace_project_config_repository.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/runtime_context_registry.dart';
import 'package:teampilot/services/storage/runtime_context_resolver.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/services/chat/team_bus/mcp/bus_bridge_locator.dart';
import 'package:teampilot/services/chat/team_bus/mcp/teammate_bus_mcp_gateway.dart';
import 'package:teampilot/services/chat/team_bus/remote/remote_bus_binding_resolver.dart';
import 'package:teampilot/services/chat/team_bus/remote/remote_member_bus_setup.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/terminal/terminal_transport_factory.dart';

import '../../support/post_frame_test_harness.dart';
import 'bus_mail_assertions.dart';
import 'bus_roster_assertions.dart';
import 'bus_task_assertions.dart';
import 'cli_test_profile.dart';
import 'docker_ssh_server.dart';
import 'integration_prerequisites.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

const kItMixedClaudeTeamId = 'it-mixed-claude';
const kMockLeaderProviderId = 'mock-leader';
const kMockWorkerProviderId = 'mock-worker';

const kLeadMember = TeamMemberConfig(
  id: 'team-lead',
  name: 'team-lead',
  provider: kMockLeaderProviderId,
);

const kWorkerMember = TeamMemberConfig(
  id: 'developer',
  name: 'developer',
  provider: kMockWorkerProviderId,
);

const kItMixedClaudeTeam = TeamProfile(
  id: kItMixedClaudeTeamId,
  name: 'IT Mixed Claude',
  cli: AgentId('claude'),
  teamMode: TeamMode.mixed,
  // The L2/L3 scenarios script `wait_for_message` park/auto-claim turns, so
  // they must opt into the legacy waiting loop now that `read` is the product
  // default (which hides the tool and stops members instead of parking them).
  memberLoopMode: MemberLoopMode.wait,
  forceWaitBeforeStop: true,
  members: [kLeadMember, kWorkerMember],
);

/// Orchestrator for L2 ChatCubit + mock model gateway integration tests.
class MixedTeamIntegrationHarness {
  MixedTeamIntegrationHarness({required this.claudePath});

  final String claudePath;

  MockModelGatewayServer? _mockServer;
  ChatCubit? cubit;

  String? _savedBusBridgeEnv;
  bool _envOverrideApplied = false;

  String get mockBaseUrl => _mockServer!.baseUri.toString();

  int get mockPort => _mockServer!.port;

  /// True when `libflutter_pty_new` is on the loader path (e.g. after `flutter build linux`).
  static bool get nativePtyAvailable =>
      IntegrationPrerequisites.nativePtyAvailable;

  /// Resolves `claude` on PATH, or null when not installed.
  static String? resolveClaudePath() =>
      IntegrationPrerequisites.resolveClaudePath();

  Future<void> startMockServer({
    Map<String, MockScenario>? scenarios,
    bool exposeToDocker = false,
  }) async {
    _forceHttpMcp();
    final server = MockModelGatewayServer.scenarios(
      scenarios ?? pingPongMixedClaudeScenarios(),
      toolNames: CliTestProfiles.forTool(const AgentId('claude')).toolName,
      adapters: [AnthropicMessagesAdapter()],
    );
    _mockServer = server;
    await server.start(
      address: exposeToDocker ? InternetAddress.anyIPv4 : null,
    );
  }

  Future<void> writeMockProviders({String? workerBaseUrl}) async {
    final port = _mockServer!.port;
    final leaderUrl = workerBaseUrl != null
        ? 'http://127.0.0.1:$port'
        : mockBaseUrl;
    final remoteWorkerUrl = workerBaseUrl ?? leaderUrl;
    await createAppProviderRepository(
      linkedCredentialLookup: null,
      basePath: testHomeStorage.paths.basePath,
      storage: testHomeStorage,
    ).saveProviders(const AgentId('claude'), [
      AppProviderConfig(
        id: kMockLeaderProviderId,
        cli: AgentId('claude'),
        name: 'Mock Leader',
        baseUrl: leaderUrl,
        apiKey: leadScriptApiKey,
      ),
      AppProviderConfig(
        id: kMockWorkerProviderId,
        cli: AgentId('claude'),
        name: 'Mock Worker',
        baseUrl: remoteWorkerUrl,
        apiKey: workerScriptApiKey,
      ),
    ]);
  }

  ChatCubit createCubit({
    required PostFrameTestHarness postFrame,
    bool Function()? reclaimIdleTerminalsEnabled,
    int Function()? reclaimIdleTerminalAfterSeconds,
    bool autoLaunchAllMembersOnConnect = true,
  }) {
    final created = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: () => claudePath,
      storage: testHomeStorage,
      automationRepository: testAutomationRepository(),
      cliExecutableResolver: (_) => claudePath,
      postFrameScheduler: postFrame.scheduler,
      autoLaunchAllMembersOnConnect: () => autoLaunchAllMembersOnConnect,
      reclaimIdleTerminalsEnabled: reclaimIdleTerminalsEnabled,
      reclaimIdleTerminalAfterSeconds: reclaimIdleTerminalAfterSeconds,
      sessionRepository: SessionRepository(
        registry: AgentCatalog.instance,
        storage: testHomeStorage,
      ),
      lifecycleService: SessionLifecycleService(
        cliToolRegistry: AgentCatalog.instance,
        storage: testHomeStorage,
        appDataBasePath: testHomeStorage.paths.basePath,
      ),
    );
    cubit = created;
    return created;
  }

  /// Session create/open must use this instance.
  ///
  /// Later member materialize and connect retries go through
  /// `_host.sessionRepository`. A throwaway `fakeHomeStorage()` repo is
  /// invisible to those paths and surfaces as `Unknown sessionId`.
  SessionRepository get sessionRepository {
    final repo = cubit?.sessionRepository;
    if (repo == null) {
      throw StateError('createCubit before sessionRepository');
    }
    return repo;
  }

  /// Full ChatCubit wiring for local-lead + Docker-SSH-worker mixed teams.
  ChatCubit createDockerCubit({
    required PostFrameTestHarness postFrame,
    required MixedTeamDockerRemote remote,
  }) {
    final registry = remote.contextRegistry;
    final profileById = remote.sshProfileById;
    final lifecycle = SessionLifecycleService(
      cliToolRegistry: AgentCatalog.instance,
      storage: testHomeStorage,
      appDataBasePath: testHomeStorage.paths.basePath,
      workContextResolver: registry.forTarget,
    );
    final created = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: () => claudePath,
      storage: testHomeStorage,
      automationRepository: testAutomationRepository(),
      cliExecutableResolver: (_) => claudePath,
      postFrameScheduler: postFrame.scheduler,
      autoLaunchAllMembersOnConnect: () => true,
      sessionRepository: SessionRepository(
        registry: AgentCatalog.instance,
        storage: testHomeStorage,
      ),
      lifecycleService: lifecycle,
      transportFactory: TerminalTransportFactory(
        sshProfileRepository: remote.sshProfileRepository,
        sshCredentialStore: remote.credentialStore,
        sshKnownHostRepository: remote.knownHostRepository,
        sshClientFactory: remote.sshClientFactory,
      ),
      sshProfileById: profileById,
      defaultTargetResolver: RuntimeTarget.local,
      remoteBusSetup: RemoteMemberBusSetup(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        resolver: RemoteBusBindingResolver(
          registry: AgentCatalog.instance.executionCapabilities,
        ),
      ),
      sessionConnect: buildSessionConnectOrchestrator(
        lifecycle: lifecycle,
        registry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        sshClientFactory: remote.sshClientFactory,
        profileById: profileById,
        contextForTarget: registry.forTarget,
        homeContext: registry.home,
        homeTarget: RuntimeTarget.local,
        isCredentialOptIn: (_) async => false,
        cliPathOverride: (_, __) async => null,
        setCliPathOverride: (_, __, ___) async {},
        loadLocalCredentials: (_) async => const [],
        localCliPath: (_) async => claudePath,
        runtimePlanBuilder: SessionRuntimePlanBuilder(
          expertResolver: ExpertCapabilityResolver(
            installSkill: (_) async => null,
            installPlugin: (_) async => null,
            installMcp: (_) async => null,
            localStore: LocalExpertStore(
              fs: testHomeStorage.fs,
              dirOverride: AppPaths(
                testHomeStorage.paths.basePath,
              ).memberHubLocalTemplatesDir,
            ),
          ),
          workspaceProjectConfig: WorkspaceProjectConfigRepository(
            storage: testHomeStorage,
          ),
        ),
      ),
    );
    cubit = created;
    return created;
  }

  /// Same as L2; remote SSH worker may need slightly longer to settle.
  Future<void> waitUntilDockerMembersReady(
    ChatCubit cubit,
    List<String> memberIds,
  ) => waitUntilMembersReady(
    cubit,
    memberIds,
    minWarmup: const Duration(seconds: 30),
    settleTimeout: const Duration(seconds: 90),
  );

  /// Worker must enter `wait_for_message` before the leader sends ping.
  Future<void> kickoffAndWaitForPingPong({
    required ChatCubit cubit,
    required String workspaceId,
    required String sessionId,
    PostFrameTestHarness? postFrame,
    Duration workerReadyTimeout = const Duration(seconds: 120),
    Duration busTimeout = const Duration(seconds: 120),
  }) async {
    await ensureWorkerParkedOnWait(
      cubit,
      sessionId: sessionId,
      postFrame: postFrame,
      timeout: workerReadyTimeout,
    );
    await _submitLeaderKickoff(cubit, postFrame: postFrame);
    await waitForPingPong(
      workspaceId: workspaceId,
      sessionId: sessionId,
      timeout: busTimeout,
    );
  }

  /// Remote worker parks on `wait_for_message` before leader `add_tasks`.
  Future<void> kickoffAndWaitForTaskDispatch({
    required ChatCubit cubit,
    required String workspaceId,
    required String sessionId,
    required String title,
    PostFrameTestHarness? postFrame,
    String workerKickoff = taskDispatchWorkerKickoff,
    String leaderKickoff = taskDispatchLeaderKickoff,
    Duration workerReadyTimeout = const Duration(seconds: 90),
    Duration busTimeout = const Duration(seconds: 90),
  }) async {
    await kickoffWorkerParkedThenLeader(
      cubit,
      sessionId: sessionId,
      postFrame: postFrame,
      workerKickoff: workerKickoff,
      leaderKickoff: leaderKickoff,
      workerReadyTimeout: workerReadyTimeout,
    );
    await waitForTaskDispatched(
      workspaceId: workspaceId,
      sessionId: sessionId,
      title: title,
      timeout: busTimeout,
    );
  }

  Future<void> verifyMockReachableFromDocker(
    MixedTeamDockerRemote remote,
  ) async {
    final url = 'http://${DockerSshServer.hostGatewayHostname}:$mockPort/';
    final out = await remote.sshClientFactory.runOnStorage(
      remote.profile,
      'wget -q -O /dev/null --timeout=5 $url 2>/dev/null; echo \$?',
      stderr: false,
    );
    final code = String.fromCharCodes(out.stdout).trim();
    if (code != '0' && code != '8') {
      throw StateError(
        'Docker worker host cannot reach mock API at $url (wget exit $code)',
      );
    }
  }

  Future<void> waitUntilMembersRunning(
    ChatCubit cubit,
    List<String> memberIds, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final sessionId = cubit.activeTab?.info.id;
      if (sessionId != null &&
          memberIds.every(
            (id) => cubit.isMemberRunning(sessionId: sessionId, memberId: id),
          )) {
        return;
      }
      await drainPendingAsyncWork();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final sessionId = cubit.activeTab?.info.id;
    throw StateError(
      'Timed out waiting for members to run: '
      '${memberIds.where((id) => sessionId == null || !cubit.isMemberRunning(sessionId: sessionId, memberId: id)).join(', ')}',
    );
  }

  /// Waits for PTY spawn plus Claude Code + MCP startup before kickoff input.
  ///
  /// [isMemberRunning] fires on first PTY output, but the Ink input box on the
  /// alternate screen often needs 15–30s more before [submitFullScreenInput]
  /// reaches the API layer.
  Future<void> waitUntilMembersReady(
    ChatCubit cubit,
    List<String> memberIds, {
    Duration minWarmup = const Duration(seconds: 20),
    Duration settleTimeout = const Duration(seconds: 45),
  }) async {
    await waitUntilMembersRunning(cubit, memberIds);

    final warmupDeadline = DateTime.now().add(minWarmup);
    while (DateTime.now().isBefore(warmupDeadline)) {
      await drainPendingAsyncWork();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    final settleDeadline = DateTime.now().add(settleTimeout);
    while (DateTime.now().isBefore(settleDeadline)) {
      if (memberIds.every((id) => _isMemberShellSettled(cubit, id))) {
        await Future<void>.delayed(const Duration(seconds: 2));
        return;
      }
      await drainPendingAsyncWork();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  /// Worker parks on SSE `wait_for_message` before the leader acts.
  ///
  /// Syncs on [TeammateBusMcpGateway.activeWaitStreamCountFor] and in-memory
  /// roster (`turnDoneBusWait`), not arbitrary delays.
  Future<void> ensureWorkerParkedOnWait(
    ChatCubit cubit, {
    required String sessionId,
    PostFrameTestHarness? postFrame,
    String workerKickoff = 'Start idle loop.',
    Duration timeout = const Duration(seconds: 120),
  }) async {
    _resetMockScenarios();
    final workerBaseline = _mockRequestCount(workerScriptApiKey);
    final bus = _busForSession(cubit, sessionId);
    final gateway = _gatewayForSession(cubit);
    // Race park detection with kickoff: turn-1 wait can be sub-second.
    final parked = waitUntilWorkerParked(
      bus: bus,
      gateway: gateway,
      sessionId: sessionId,
      memberId: kWorkerMember.id,
      timeout: timeout,
    );
    await _submitWorkerKickoff(cubit, kickoff: workerKickoff);
    final workerInLoop = await _waitForNewMockRequest(
      workerScriptApiKey,
      afterCount: workerBaseline,
      timeout: timeout,
    );
    if (!workerInLoop) {
      throw StateError(
        'Worker never hit mock API after kickoff '
        '(expected $workerScriptApiKey request)',
      );
    }
    await parked;
    await drainPendingAsyncWork(rounds: 10);
    if (postFrame != null) {
      await postFrame.flush();
    }
  }

  /// Worker parks, then leader kickoff (task-dispatch / ping-pong L2/L3 flows).
  Future<void> kickoffWorkerParkedThenLeader(
    ChatCubit cubit, {
    required String sessionId,
    PostFrameTestHarness? postFrame,
    String workerKickoff = 'Start idle loop.',
    String leaderKickoff = 'Coordinate the team.',
    Duration workerReadyTimeout = const Duration(seconds: 90),
  }) async {
    await ensureWorkerParkedOnWait(
      cubit,
      sessionId: sessionId,
      postFrame: postFrame,
      workerKickoff: workerKickoff,
      timeout: workerReadyTimeout,
    );
    await _submitLeaderKickoff(
      cubit,
      postFrame: postFrame,
      kickoff: leaderKickoff,
    );
    await drainPendingAsyncWork(rounds: 15);
    if (postFrame != null) {
      await postFrame.flush();
    }
  }

  TeamBus? _busForSession(ChatCubit? cubit, String sessionId) =>
      cubit?.tabStore.getOpenTabBySessionId(sessionId)?.teamBus;

  TeammateBusMcpGateway? _gatewayForSession(ChatCubit? cubit) =>
      cubit?.teammateBusMcpGateway;

  Future<void> kickoffMembers(
    ChatCubit cubit, {
    PostFrameTestHarness? postFrame,
    String workerKickoff = 'Start idle loop.',
    String leaderKickoff = 'Coordinate the team.',
  }) async {
    const maxAttempts = 8;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      _resetMockScenarios();
      final workerBaseline = _mockRequestCount(workerScriptApiKey);
      final leaderBaseline = _mockRequestCount(leadScriptApiKey);
      await _submitKickoffOnce(
        cubit,
        postFrame: postFrame,
        workerKickoff: workerKickoff,
        leaderKickoff: leaderKickoff,
      );

      final workerHit = await _waitForNewMockRequest(
        workerScriptApiKey,
        afterCount: workerBaseline,
        timeout: const Duration(seconds: 25),
      );
      if (workerHit) {
        final leaderHit = await _waitForNewMockRequest(
          leadScriptApiKey,
          afterCount: leaderBaseline,
          timeout: const Duration(seconds: 15),
        );
        if (!leaderHit) {
          await _submitLeaderKickoff(
            cubit,
            postFrame: postFrame,
            kickoff: leaderKickoff,
          );
        }
        return;
      }

      if (attempt < maxAttempts - 1) {
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    }
    throw StateError(
      'Mock model gateway received no requests after $maxAttempts kickoff attempts',
    );
  }

  Future<void> _submitKickoffOnce(
    ChatCubit cubit, {
    PostFrameTestHarness? postFrame,
    String workerKickoff = 'Start idle loop.',
    String leaderKickoff = 'Coordinate the team.',
  }) async {
    await _submitWorkerKickoff(cubit, kickoff: workerKickoff);
    await _submitLeaderKickoff(
      cubit,
      postFrame: postFrame,
      kickoff: leaderKickoff,
    );
  }

  Future<void> _submitFullScreenKickoff(
    TerminalSession shell,
    String text,
  ) async {
    if (shell.runtimeTarget.namespace.isSsh) {
      // Bracketed paste + CR in one Future can lose the Enter over SSH latency;
      // stage text, settle, then submit on its own chain slot.
      await shell.input.pasteText(text);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await shell.input.submitPendingCr();
    } else {
      await shell.input.submitFullScreenInput(text);
    }
  }

  Future<void> submitWorkerKickoffOnly(
    ChatCubit cubit, {
    String kickoff = taskDispatchWorkerKickoff,
  }) async {
    _resetMockScenarios();
    await _submitWorkerKickoff(cubit, kickoff: kickoff);
  }

  /// Leader-only kickoff — does not [selectMember] the worker (avoids lazy
  /// spawn before TeamBus materialize+doorbell).
  Future<void> submitLeaderKickoffOnly(
    ChatCubit cubit, {
    PostFrameTestHarness? postFrame,
    String kickoff = 'Coordinate the team.',
  }) async {
    _resetMockScenarios();
    await _submitLeaderKickoff(cubit, postFrame: postFrame, kickoff: kickoff);
  }

  Future<void> _submitWorkerKickoff(
    ChatCubit cubit, {
    String kickoff = 'Start idle loop.',
  }) async {
    cubit.selectMember(kWorkerMember.id);
    final worker = cubit.currentSession;
    if (worker == null) {
      throw StateError('worker shell missing before kickoff');
    }
    await _submitFullScreenKickoff(worker, kickoff);
    await drainPendingAsyncWork(rounds: 20);
  }

  Future<void> _submitLeaderKickoff(
    ChatCubit cubit, {
    PostFrameTestHarness? postFrame,
    String kickoff = 'Coordinate the team.',
  }) async {
    cubit.selectMember(kLeadMember.id);
    final leader = cubit.currentSession;
    if (leader == null) {
      throw StateError('leader shell missing before kickoff');
    }
    await _submitFullScreenKickoff(leader, kickoff);
    await drainPendingAsyncWork(rounds: 10);
    if (postFrame != null) {
      await postFrame.flush();
    }
  }

  void _resetMockScenarios() => _mockServer?.resetScenarios();

  int _mockRequestCount(String apiKey) =>
      _mockServer?.requestCountFor(apiKey) ?? 0;

  Future<bool> _waitForNewMockRequest(
    String apiKey, {
    required int afterCount,
    required Duration timeout,
  }) async {
    final server = _mockServer;
    if (server == null) return false;
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (server.requestCountFor(apiKey) > afterCount) {
        return true;
      }
      await drainPendingAsyncWork();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return false;
  }

  bool _isMemberShellSettled(ChatCubit cubit, String memberId) {
    cubit.selectMember(memberId);
    final shell = cubit.currentSession;
    if (shell == null || !shell.isRunning) return false;
    return !shell.activityTracker.isWorking;
  }

  TerminalSession? memberShell(ChatCubit cubit, String memberId) {
    cubit.selectMember(memberId);
    return cubit.currentSession;
  }

  Future<void> waitForPingPong({
    required String workspaceId,
    required String sessionId,
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final root = testHomeStorage.paths.basePath;

    final workerPing = await waitForBusMail(
      teampilotRoot: root,
      workspaceId: workspaceId,
      sessionId: sessionId,
      memberId: kWorkerMember.id,
      timeout: timeout,
      where: (row) => row['from'] == kLeadMember.id && row['content'] == 'ping',
    );
    if (!workerPing) {
      throw StateError(
        'Timed out waiting for worker mail: ping from ${kLeadMember.id}',
      );
    }

    final leaderPong = await waitForBusMail(
      teampilotRoot: root,
      workspaceId: workspaceId,
      sessionId: sessionId,
      memberId: kLeadMember.id,
      timeout: timeout,
      where: (row) =>
          row['from'] == kWorkerMember.id && row['content'] == 'pong',
    );
    if (!leaderPong) {
      throw StateError(
        'Timed out waiting for leader mail: pong from ${kWorkerMember.id}',
      );
    }
  }

  Future<void> waitForTaskDispatched({
    required String workspaceId,
    required String sessionId,
    required String title,
    String assignee = 'developer',
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final claimed = await waitForTaskClaimedByTitle(
      teampilotRoot: testHomeStorage.paths.basePath,
      workspaceId: workspaceId,
      sessionId: sessionId,
      title: title,
      assignee: assignee,
      timeout: timeout,
    );
    if (!claimed) {
      throw StateError(
        'Timed out waiting for task "$title" to be claimed by $assignee',
      );
    }
  }

  Future<void> waitForTaskCompleted({
    required String workspaceId,
    required String sessionId,
    required String title,
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final done = await waitForTaskDoneByTitle(
      teampilotRoot: testHomeStorage.paths.basePath,
      workspaceId: workspaceId,
      sessionId: sessionId,
      title: title,
      timeout: timeout,
    );
    if (!done) {
      throw StateError('Timed out waiting for task "$title" to be marked done');
    }
  }

  Future<void> waitForWorkerMail({
    required String workspaceId,
    required String sessionId,
    required String fromMemberId,
    required String content,
    Duration timeout = const Duration(seconds: 90),
    Future<void> Function()? pump,
  }) async {
    final ok = await waitForBusMail(
      teampilotRoot: testHomeStorage.paths.basePath,
      workspaceId: workspaceId,
      sessionId: sessionId,
      memberId: kWorkerMember.id,
      timeout: timeout,
      pump: pump,
      where: (row) => row['from'] == fromMemberId && row['content'] == content,
    );
    if (!ok) {
      throw StateError(
        'Timed out waiting for worker mail from $fromMemberId: $content',
      );
    }
  }

  Future<void> waitForLeaderMail({
    required String workspaceId,
    required String sessionId,
    required String fromMemberId,
    required String content,
    Duration timeout = const Duration(seconds: 90),
    Future<void> Function()? pump,
  }) async {
    final ok = await waitForBusMail(
      teampilotRoot: testHomeStorage.paths.basePath,
      workspaceId: workspaceId,
      sessionId: sessionId,
      memberId: kLeadMember.id,
      timeout: timeout,
      pump: pump,
      where: (row) => row['from'] == fromMemberId && row['content'] == content,
    );
    if (!ok) {
      throw StateError(
        'Timed out waiting for leader mail from $fromMemberId: $content',
      );
    }
  }

  TeamBus? tabBus(String sessionId) =>
      cubit?.tabStore.getOpenTabBySessionId(sessionId)?.teamBus;

  TeammateBusMcpGateway? tabGateway(ChatCubit? cubit) =>
      _gatewayForSession(cubit ?? this.cubit);

  /// Worker-only kickoff until SSE `wait_for_message` is observable (local PTY).
  Future<void> parkWorkerOnWait(
    ChatCubit cubit, {
    required String sessionId,
    PostFrameTestHarness? postFrame,
    String workerKickoff = taskDispatchWorkerKickoff,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    await ensureWorkerParkedOnWait(
      cubit,
      sessionId: sessionId,
      postFrame: postFrame,
      workerKickoff: workerKickoff,
      timeout: timeout,
    );
  }

  Future<void> dumpFailureArtifacts({
    String? workspaceId,
    String? sessionId,
    ChatCubit? cubit,
  }) async {
    // ignore: avoid_print
    print(_mockServer?.dumpDiagnostics() ?? 'mockServer: not started');
    // ignore: avoid_print
    print('claudePath: $claudePath');
    if (workspaceId != null && sessionId != null) {
      await _dumpClaudeSettings(workspaceId: workspaceId, sessionId: sessionId);
      await dumpBusRosterDiagnostics(
        bus: _busForSession(cubit ?? this.cubit, sessionId),
        gateway: _gatewayForSession(cubit ?? this.cubit),
        sessionId: sessionId,
      );
      await dumpBusMailDiagnostics(
        teampilotRoot: testHomeStorage.paths.basePath,
        workspaceId: workspaceId,
        sessionId: sessionId,
        memberIds: [kLeadMember.id, kWorkerMember.id],
      );
      await dumpBusTaskDiagnostics(
        teampilotRoot: testHomeStorage.paths.basePath,
        workspaceId: workspaceId,
        sessionId: sessionId,
      );
    }
  }

  Future<void> _dumpClaudeSettings({
    required String workspaceId,
    required String sessionId,
  }) async {
    final root = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    ).sessionRuntimeDir(workspaceId, sessionId);
    final dir = Directory(root);
    if (!await dir.exists()) {
      // ignore: avoid_print
      print('--- claude settings: runtime dir missing ($root)');
      return;
    }
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name != '.claude.json' &&
          !entity.path.contains(
            '${Platform.pathSeparator}settings${Platform.pathSeparator}',
          )) {
        continue;
      }
      if (!name.endsWith('.json')) continue;
      // ignore: avoid_print
      print('--- claude settings: ${entity.path}');
      // ignore: avoid_print
      print(await entity.readAsString());
    }
  }

  Future<void> dispose() async {
    final activeCubit = cubit;
    cubit = null;
    if (activeCubit != null) {
      await activeCubit.close();
    }
    await _mockServer?.stop();
    _mockServer = null;
    _restoreBusBridgeEnv();
  }

  void _forceHttpMcp() {
    try {
      _savedBusBridgeEnv = Platform.environment[BusBridgeLocator.envOverride];
      Platform.environment[BusBridgeLocator.envOverride] =
          '/dev/null/teampilot-it-no-bridge';
      _envOverrideApplied = true;
    } on UnsupportedError {
      // `flutter test` exposes an unmodifiable environment map; rely on no
      // runnable bridge being present in the test runner instead.
      _envOverrideApplied = false;
    }
  }

  void _restoreBusBridgeEnv() {
    if (!_envOverrideApplied) return;
    final saved = _savedBusBridgeEnv;
    _savedBusBridgeEnv = null;
    _envOverrideApplied = false;
    try {
      if (saved == null) {
        Platform.environment.remove(BusBridgeLocator.envOverride);
      } else {
        Platform.environment[BusBridgeLocator.envOverride] = saved;
      }
    } on UnsupportedError {
      // Best-effort restore only.
    }
  }
}

/// Docker SSH host + runtime contexts for mixed-team integration tests.
class MixedTeamDockerRemote {
  MixedTeamDockerRemote._({
    required this.server,
    required this.profile,
    required this.sshClientFactory,
    required this.sshProfileRepository,
    required this.credentialStore,
    required this.knownHostRepository,
    required this.contextRegistry,
  });

  static const profileId = 'it-mixed-docker';
  static const remoteWorkspacePath = '/home/testuser/workspace';

  final DockerSshServer server;
  final SshProfile profile;
  final SshClientFactory sshClientFactory;
  final SshProfileRepository sshProfileRepository;
  final SshCredentialStore credentialStore;
  final SshKnownHostRepository knownHostRepository;
  final RuntimeContextRegistry contextRegistry;

  String get sshTargetId => 'ssh:$profileId';

  SshProfile? sshProfileById(String id) => id == profileId ? profile : null;

  static Future<MixedTeamDockerRemote> start() async {
    final server = await DockerSshServer.startMixed(
      clientRoot: Directory.current.path,
    );
    final credentials = InMemorySshCredentialStore();
    final knownHosts = InMemorySshKnownHostRepository();
    await credentials.savePassword(profileId, DockerSshServer.defaultPassword);

    final profile = SshProfile(
      id: profileId,
      name: 'docker-it-mixed',
      host: server.host,
      port: server.port,
      username: DockerSshServer.defaultUsername,
    );

    final sshProfileRepository = SshProfileRepository(storage: testHomeStorage);
    await sshProfileRepository.save(profile);

    final sshClientFactory = SshClientFactory(
      credentialStore: credentials,
      knownHostRepository: knownHosts,
      onHostKeyPrompt: (_) async => true,
    );

    await sshClientFactory.runOnStorage(
      profile,
      'mkdir -p $remoteWorkspacePath',
      stderr: false,
    );

    final resolver = RuntimeContextResolver(
      sshClientFactory: sshClientFactory,
      nativeAppDataPath: testHomeStorage.paths.basePath,
      nativeCwd: testHomeStorage.cwd,
    );
    final registry = RuntimeContextRegistry(
      resolver: resolver,
      homeTarget: RuntimeTarget.local(),
      sshProfileById: (id) => id == profileId ? profile : null,
    );
    await registry.ensureHome();

    return MixedTeamDockerRemote._(
      server: server,
      profile: profile,
      sshClientFactory: sshClientFactory,
      sshProfileRepository: sshProfileRepository,
      credentialStore: credentials,
      knownHostRepository: knownHosts,
      contextRegistry: registry,
    );
  }

  Future<void> dispose() async {
    sshClientFactory.disconnectAll();
    await server.stop();
  }
}
