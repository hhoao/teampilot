import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show WorkTargetKind;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show ExecutionTransport;

import '../../../../models/app_session.dart';
import '../../../../models/acp_session_selection.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import '../../../../models/workspace.dart';
import '../../../../models/workspace_launch_context.dart';
import '../../../acp/acp_chat_strings.dart';
import '../../../acp/acp_chat_transcript.dart';
import '../../../acp/acp_agent_session_store.dart';
import '../../../acp/acp_frame_logger.dart';
import '../../../acp/acp_mcp_servers.dart';
import '../../../acp/acp_session_files.dart';
import '../../../acp/acp_proxy_install.dart';
import '../../../acp/acp_proxy_route.dart';
import '../../../acp/acp_session_runtime.dart';
import '../../../acp/acp_tool_bubble.dart';
import '../../../acp/package_acp_session_runtime.dart';
import '../../../agent_runtime/acp_transport_byte_adapter.dart';
import '../../../agent_runtime/production_seat_connector.dart';
import '../../../acp/acp_ssh_transport.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../../../io/filesystem.dart';
import '../../../ssh/ssh_client_factory.dart';
import '../../../ssh/ssh_member_session.dart';
import '../../../storage/home_storage.dart';
import '../../team_bus/mcp/member_bus_mcp_transport_resolver.dart';
import '../../team_bus/remote/remote_member_bus_setup.dart';
import '../../runtime/runtime_extra_mcp_servers.dart';
import '../../rewind/rewind_work_gate.dart';
import '../../rewind/seat_rewind_policy.dart';
import '../../rewind/seat_rewind_store.dart';
import '../../../../cubits/session/acp/acp_chat_runtime_cubit.dart';
import '../../../../cubits/session/acp/acp_transport_wiring.dart';
import '../../../../utils/logging/logger.dart';
import '../session/member_acp_stamp.dart';
import '../session_launch_host.dart';
import '../../session/chat_tab.dart';
import 'acp_launch_environment.dart';
import 'connect_shell_result.dart';
import 'session_connect_executor.dart';
import 'session_connect_job.dart';

/// Test seam for the extra MCP map mixed ACP attach stages and forwards.
typedef AcpMemberExtraMcp =
    Map<String, Map<String, Object?>> Function({
      required AppSession session,
      required TeamMemberConfig member,
    });

/// Optional mixed-seat lifecycle gate (auth sync, bus ready) before ACP spawn.
/// Null from tests that skip [SessionLaunchService.configureLaunchComponents].
typedef AcpMemberLifecycleGate =
    Future<ConnectShellResult?> Function({
      required TeamProfile team,
      required TeamMemberConfig member,
      required AppSession session,
      required String sessionId,
      required bool teamBusInstalled,
      Map<String, Map<String, Object?>>? extraMcpServers,
    });

/// Personal and mixed-seat ACP attach. [SessionLaunchService] delegates here
/// so the service does not grow the spawn path.
class AcpRuntimeAttach {
  AcpRuntimeAttach({
    required SessionLaunchHost host,
    required HomeStorage storage,
    required this.workspaceById,
    required this.launchWorkTarget,
    this.packageRuntimeOwner,
    this.runtimeFactory,
    this.preparePersonalContribution,
    this.prepareTeamConnect,
    this.extraMcpForMember,
    this.memberLifecycleGate,
    this.prepareRemoteStaging,
    this.sshLaunchFactory,
    this.touchUserActivity,
    this.rewindGate,
    this.rewindPolicy,
    this.terminalResources,
    AgentExecutionCapabilities? executionCapabilities,
    this.acpSelectionPersister,
  }) : _host = host,
       _storage = storage,
       _executionCapabilities =
           executionCapabilities ?? host.executionCapabilities;

  final SessionLaunchHost _host;
  final HomeStorage _storage;
  final AgentExecutionCapabilities _executionCapabilities;

  /// Host-owned registry for long-running services the agent declares.
  /// Injected by the app composition root; null in fixture/test hosts.
  final TerminalResourceHost? terminalResources;
  final Workspace? Function(String workspaceId) workspaceById;
  final RuntimeTarget Function(AppSession session, {String? memberId})
  launchWorkTarget;

  /// App-owned package runtime. Null is only valid when [runtimeFactory]
  /// injects a test runtime; production always passes an owner.
  final PackageAcpRuntimeOwner? packageRuntimeOwner;
  final AcpRuntimeFactory? runtimeFactory;
  final AcpContributionEnvBuilder? preparePersonalContribution;
  final AcpTeamConnectPrepare? prepareTeamConnect;
  final AcpMemberExtraMcp? extraMcpForMember;

  /// Debounced `session.updatedAt` bump for operator prompts (production wires
  /// `SessionLaunchService.touchOnUserActivity`). Null in tests.
  final void Function(String sessionId)? touchUserActivity;

  /// Production wires [SessionLaunchService.lifecycleGateBeforeAttach] here.
  AcpMemberLifecycleGate? memberLifecycleGate;

  /// Test seam: skip the production remote staging.
  final AcpRemoteStagingBuilder? prepareRemoteStaging;

  /// Test seam: skip opening a real member SSH session.
  final AcpSshLaunchFactory? sshLaunchFactory;

  /// Shared with [RewindForkService] so a snapshot skips an in-progress
  /// rewind or fork, and rewind waits for this callback's commit.
  final RewindWorkGate? rewindGate;

  /// Shared eligibility/path policy. Null in tests that do not checkpoint.
  final SeatRewindPolicy? rewindPolicy;

  /// Persists a live mode/config change so the next attach restores it.
  final AcpSelectionPersister? acpSelectionPersister;

  /// Terminal-less personal ACP: attach a cubit and spawn `session.cli`
  /// locally, or on the remote host when the launch target uses SSH.
  Future<bool> attachAcpRuntime(
    SessionConnectJob job,
    AppSession session,
  ) async {
    final tab = _host.tabStore.getOpenTabBySessionId(session.sessionId);
    if (tab == null) return false;
    final firstPrompt = job.request.firstPrompt?.trim() ?? '';
    final existing = tab.acpRuntime;
    if (existing != null) {
      if (firstPrompt.isNotEmpty) existing.sendPrompt(firstPrompt);
      tab.reclaimedAcpRuntime = false;
      _host.updateTabRunning(tab.sessionId);
      return true;
    }
    final cli = session.cli;
    if (cli == null) {
      throw StateError('ACP session requires session.cli');
    }
    final workspace = job.workspace ?? workspaceById(session.workspaceId);
    final launchTarget = launchWorkTarget(session);
    final remote = usesSshTransport(launchTarget.kind);
    final workingDirectory = _personalWorkingDirectory(session, job.workspace);

    late final String executable;
    late final String sessionToolDir;
    late final Map<String, String> baseEnv;
    var extraMcpServers = const <String, Map<String, Object?>>{};
    if (remote) {
      if (workspace == null) {
        throw StateError('Simple session requires workspace');
      }
      final build = prepareRemoteStaging ?? _productionRemoteStaging;
      final prepared = await build(
        session: session,
        workspace: workspace,
        launchTarget: launchTarget,
      );
      final selected = selectAcpRemoteLaunch(
        prepared: prepared,
        localExecutable: _host.shellFactory.executableFor(cli),
        localSessionToolDir: _sessionToolDir(session, cli),
      );
      executable = selected.executable;
      sessionToolDir = selected.sessionToolDir;
      baseEnv = selected.env;
    } else {
      executable = _host.shellFactory.executableFor(cli);
      sessionToolDir = _sessionToolDir(session, cli);
      final agentStatus = await _resolveAcpAgentStatus(
        session: session,
        launchTarget: launchTarget,
        memberId: session.sessionId,
        cli: cli,
        skipPermissions: session.acpPermission.requiresDangerousExecution,
      );
      // App-owned MCP (catalog / team-composer / session SSH) stages into the
      // seat config files, matching the PTY simple-connect path. Personal ACP
      // previously dropped these, so config-reading CLIs (opencode/cursor)
      // never saw e.g. the session SSH server.
      if (workspace != null) {
        extraMcpServers = _personalExtraMcp(
          session: session,
          workspace: workspace,
          cli: cli,
          launchTarget: launchTarget,
          agentStatus: agentStatus,
        );
      }
      var env = await _personalLaunchEnv(
        session,
        job,
        workspace,
        launchTarget,
        agentStatus: agentStatus,
        extraMcpServers: extraMcpServers,
      );
      env = _withAgentStatusEnvironment(cli, agentStatus != null, env);
      baseEnv = env;
    }

    final sshLaunch = remote
        ? (sshLaunchFactory ?? productionSshLaunch)(
            session: session,
            launchTarget: launchTarget,
          )
        : null;
    final proxyHooks = remote
        ? _acpProxyHooks(
            session: session,
            launchTarget: launchTarget,
            cliId: cli.value,
          )
        : null;

    final remoteAdapterPath = remote
        ? await _resolveRemoteAdapterPath(cli, launchTarget)
        : null;
    final cubit = _cubit(
      session: session,
      cli: cli,
      personal: true,
      memberId: null,
      launchTarget: launchTarget,
      sshLaunch: sshLaunch,
      probeProxy: proxyHooks?.probe,
      openForward: proxyHooks?.openForward,
      remoteAdapterPath: remoteAdapterPath,
      launchProvider: session.provider,
      launchModel: session.model,
      // The stored selection belongs to the seat, not to the launch that
      // created it: every attach restores what the operator last chose, and a
      // mode/config switch inside the session rewrites it (see the cubit's
      // selection persister). A row with no stored mode falls back to the
      // package default in the cubit.
      sessionMode: session.acpMode,
      sessionConfig: session.acpConfig,
      permissionPolicy: session.acpPermission,
      onTurnCheckpoint: _turnCheckpointCallback(
        session: session,
        cli: cli,
        memberId: null,
        launchTarget: launchTarget,
      ),
    );
    tab.acpRuntime = cubit;
    tab.reclaimedAcpRuntime = false;
    _host.updateTabRunning(tab.sessionId);
    // A lazy attach-then-send owns the very first turn: queue the prompt on the
    // cubit *before* the handshake so its bubble is visible immediately and
    // `start()` dispatches it instead of running a launch-time history replay
    // (`session/load`), which would swallow the turn's live updates.
    if (firstPrompt.isNotEmpty) cubit.sendPrompt(firstPrompt);
    await _ensureHostedTerminalResources(
      cli: cli,
      executable: executable,
      remote: remote,
    );
    await cubit.start(
      executable: executable,
      sessionToolDir: sessionToolDir,
      workingDirectory: workingDirectory,
      baseEnv: baseEnv,
      mcpServers: acpMcpServersFromExtra(extraMcpServers),
      permissionPolicy: session.acpPermission,
      additionalDirectories: [_storage.context.skillsRoot],
    );
    if (_host.isClosed) return true;
    _host.finishSessionConnect(session.sessionId);
    _host.updateTabRunning(tab.sessionId);
    return true;
  }

  /// Production remote staging: the same orchestration the PTY path uses, so
  /// the remote workspace is provisioned and `remoteCliPath` /
  /// `plan.memberConfigDir` / `plan.env` are the remote values.
  Future<AcpPreparedSimpleConnect> _productionRemoteStaging({
    required AppSession session,
    required Workspace workspace,
    required RuntimeTarget launchTarget,
  }) {
    return _host.sessionConnect.prepareSimpleConnect(
      session: session,
      workspace: workspace,
      launchTarget: launchTarget,
    );
  }

  /// Reads the per-target ACP adapter override for a remote launch. `null`
  /// keeps today's behavior (resolve the bare adapter name via remote PATH).
  Future<String?> _resolveRemoteAdapterPath(
    AgentId cli,
    RuntimeTarget launchTarget,
  ) async {
    final resolver = _host.acpAdapterPathOverride;
    if (resolver == null) return null;
    try {
      final path = (await resolver(launchTarget.id, cli.value))?.trim() ?? '';
      return path.isEmpty ? null : path;
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-remote] adapter override lookup failed target=${launchTarget.id} '
        'cli=${cli.value}',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// Production SSH launch: opens (and stores on the tab) one member SSH
  /// session, then hands out exec channels over it. Keyed by [memberId] for
  /// team seats (matching [ChatTab.closeMemberSshSession]) and by
  /// `session.sessionId` for a personal remote session.
  @visibleForTesting
  AcpSshLaunch productionSshLaunch({
    required AppSession session,
    required RuntimeTarget launchTarget,
    String? memberId,
  }) {
    final profile = _host.shellFactory.profileFor(launchTarget);
    if (_host.shellFactory.sshClientFactory == null || profile == null) {
      throw StateError(
        'ACP remote session requires an SSH profile and client factory',
      );
    }
    return (
      profile: profile,
      openChannel: (command) async {
        final memberSession = await _memberSession(
          session: session,
          launchTarget: launchTarget,
          memberId: memberId,
        );
        return DartSsh2AcpChannel.worker(await memberSession.openExec(command));
      },
    );
  }

  /// Shared member session for the exec channel and the proxy probe.
  Future<SshMemberSession> _memberSession({
    required AppSession session,
    required RuntimeTarget launchTarget,
    String? memberId,
  }) async {
    final factory = _host.shellFactory.sshClientFactory;
    final profile = _host.shellFactory.profileFor(launchTarget);
    if (factory == null || profile == null) {
      throw StateError(
        'ACP remote session requires an SSH profile and client factory',
      );
    }
    final tab = _host.tabStore.getOpenTabBySessionId(session.sessionId);
    if (tab == null) {
      throw StateError(
        'ACP remote session tab missing session=${session.sessionId}',
      );
    }
    final key = memberId ?? session.sessionId;
    final existing = tab.sshSessions[key];
    if (existing != null) return existing;
    final opened = await SshMemberSession.open(factory, profile);
    tab.attachSshSession(key, opened);
    return opened;
  }

  /// Production-only proxy probe. An injected [sshLaunchFactory] keeps exec.
  ({AcpProxyRouteProbe probe, AcpProxyForwardOpener openForward})?
  _acpProxyHooks({
    required AppSession session,
    required RuntimeTarget launchTarget,
    required String cliId,
    String? memberId,
  }) {
    if (sshLaunchFactory != null) return null;
    return (
      probe: () => _probeAcpProxy(
        session: session,
        launchTarget: launchTarget,
        memberId: memberId,
        cliId: cliId,
      ),
      openForward: (port) => _openAcpProxyForward(launchTarget, port),
    );
  }

  Future<AcpProxyRoute> _probeAcpProxy({
    required AppSession session,
    required RuntimeTarget launchTarget,
    required String cliId,
    String? memberId,
  }) async {
    try {
      final member = await _memberSession(
        session: session,
        launchTarget: launchTarget,
        memberId: memberId,
      );
      final output = await member.run(acpProxyProbeScript());
      return decideAcpProxyRouteFromProbe(
        output: output,
        pinnedVersion: acpProxyPinnedVersion,
        cliId: cliId,
      );
    } on Object catch (error) {
      appLogger.w('[acp-proxy] probe failed: $error');
      return const AcpProxyExecRoute(acpProxyRouteProbeFailed);
    }
  }

  Future<SshForwardByteChannel> _openAcpProxyForward(
    RuntimeTarget launchTarget,
    int port,
  ) {
    final factory = _host.shellFactory.sshClientFactory;
    final profile = _host.shellFactory.profileFor(launchTarget);
    if (factory == null || profile == null) {
      throw StateError(
        'ACP proxy forward requires an SSH profile and client factory',
      );
    }
    return factory.openForwardChannel(profile, '127.0.0.1', port);
  }

  /// Mixed-seat ACP. False lets the caller fall through to PTY.
  Future<bool> attachMemberAcpRuntime(
    SessionConnectJob job,
    AppSession session,
    ResolvedLaunchMembers resolved,
  ) async {
    final member = resolved.member;
    final team = resolved.team;
    final workspace = job.workspace ?? workspaceById(session.workspaceId);
    final launchTarget = _memberLaunchTarget(session, workspace, member.id);
    if (team == null ||
        !shouldAttachMemberAcp(
          executionCapabilities: _executionCapabilities,
          session: session,
          memberId: member.id,
          targetId: launchTarget.id,
        )) {
      return false;
    }
    final tab = _host.tabStore.getOpenTabBySessionId(session.sessionId);
    if (tab == null) return false;
    final existing = tab.acpRuntimes[member.id];
    if (existing != null) {
      _host.updateTabRunning(tab.sessionId);
      return true;
    }
    if (workspace == null) {
      throw StateError('Team session requires workspace');
    }
    final cli = resolved.cli;
    final remote = usesSshTransport(launchTarget.kind);
    RemoteBusBinding? mixedRemoteBinding;
    if (remote && team.teamMode == TeamMode.mixed && tab.teamBus != null) {
      final gateway = _host.teammateBusMcpGateway;
      await gateway.ensureStarted();
      final mixedBus = gateway.isSessionRegistered(session.sessionId);
      if (mixedBus && remote) {
        final memberSession = await _memberSshSession(
          tab: tab,
          session: session,
          launchTarget: launchTarget,
          key: member.id,
        );
        mixedRemoteBinding = await _bindMixedRemoteBus(
          tab: tab,
          session: session,
          launchTarget: launchTarget,
          member: member,
          cli: cli,
          memberSession: memberSession,
        );
      }
    }
    final injectedExtra = extraMcpForMember?.call(
      session: session,
      member: member,
    );
    final extra =
        injectedExtra ??
        await _productionExtraMcp(
          tab: tab,
          session: session,
          team: resolved.team,
          member: member,
          cli: cli,
          launchTarget: launchTarget,
          workspace: workspace,
          mixedRemoteBinding: mixedRemoteBinding,
        );
    final work = session.workDirsForMember(
      member.id,
      folders: WorkspaceLaunchContext(
        session: session,
        workspace: workspace,
        usesPosixPaths: _storage.usesPosixPaths,
      ).folderCatalog,
      usesPosixPaths: _storage.usesPosixPaths,
    );
    final binding = session.bindingFor(member.id);
    final permissionPolicy =
        binding?.acpPermission ?? LaunchSecurityPolicy.fullAccess;
    final agentStatus = await _resolveAcpAgentStatus(
      session: session,
      launchTarget: launchTarget,
      memberId: member.id,
      cli: cli,
      skipPermissions: permissionPolicy.requiresDangerousExecution,
    );
    final staged = await prepareAcpTeamLaunchEnvironment(
      prepareTeamConnect:
          prepareTeamConnect ?? _productionTeamPrepare(work.addDirs),
      session: session,
      team: team,
      member: member,
      workspace: workspace,
      launchTarget: launchTarget,
      workingDirectory: work.workingDirectory,
      extraMcpServers: extra,
      agentStatus: agentStatus,
    );
    final gate = memberLifecycleGate;
    if (gate != null) {
      final gated = await gate(
        team: team,
        member: member,
        session: session,
        sessionId: session.sessionId,
        teamBusInstalled: tab.teamBus != null,
        extraMcpServers: extra,
      );
      if (gated != null) {
        throw StateError(
          'ACP member lifecycle ${gated.name} member=${member.id}',
        );
      }
      appLogger.d(
        '[session-launch] acp member lifecycle gate done member=${member.id}',
      );
    }
    final executable = remote
        ? _remoteMemberExecutable(staged)
        : _host.shellFactory.executableFor(cli);
    final sshLaunch = remote
        ? sshLaunchFactory?.call(
                session: session,
                launchTarget: launchTarget,
              ) ??
              productionSshLaunch(
                session: session,
                launchTarget: launchTarget,
                memberId: member.id,
              )
        : null;
    final proxyHooks = remote
        ? _acpProxyHooks(
            session: session,
            launchTarget: launchTarget,
            cliId: cli.value,
            memberId: member.id,
          )
        : null;
    final remoteAdapterPath = remote
        ? await _resolveRemoteAdapterPath(cli, launchTarget)
        : null;
    final cubit = _cubit(
      session: session,
      cli: cli,
      personal: false,
      memberId: member.id,
      launchTarget: launchTarget,
      sshLaunch: sshLaunch,
      probeProxy: proxyHooks?.probe,
      openForward: proxyHooks?.openForward,
      remoteAdapterPath: remoteAdapterPath,
      launchProvider: member.provider,
      launchModel: member.model,
      // Each seat restores its own stored selection; a member that never
      // stored one falls back to the package default in the cubit.
      sessionMode: binding?.acpMode ?? '',
      sessionConfig: binding?.acpConfig ?? const {},
      permissionPolicy: permissionPolicy,
      onTurnCheckpoint: _turnCheckpointCallback(
        session: session,
        cli: cli,
        memberId: member.id,
        launchTarget: launchTarget,
      ),
    );
    tab.attachAcp(member.id, cubit);
    _listenForMemberIdle(tab, member.id, cubit);
    _host.updateTabRunning(tab.sessionId);
    // Same moment as PTY `onProcessStarted`: unblock send()'s materialize
    // wait and allow MailArrived doorbells. Do this before `cubit.start`
    // (ACP session/new is often >20s) so TeamBus is not stuck in
    // `materializing` until Cursor's 60s MCP timeout.
    tab.teamBus?.markMemberRunning(member.id);
    _host.memberMaterializer.markMemberReady(session.sessionId, member.id);
    await _ensureHostedTerminalResources(
      cli: cli,
      executable: executable,
      remote: remote,
    );
    await cubit.start(
      executable: executable,
      sessionToolDir: _memberSessionToolDir(
        session,
        cli,
        staged.memberConfigDir,
      ),
      workingDirectory: staged.workingDirectory,
      baseEnv: _withAgentStatusEnvironment(
        cli,
        agentStatus != null,
        staged.env,
      ),
      mcpServers: staged.mcpServers,
      permissionPolicy:
          session.bindingFor(member.id)?.acpPermission ??
          LaunchSecurityPolicy.fullAccess,
      additionalDirectories: [_storage.context.skillsRoot],
    );
    if (_host.isClosed) return true;
    _host.finishSessionConnect(session.sessionId);
    _host.updateTabRunning(tab.sessionId);
    return true;
  }

  /// Remote seats must spawn the CLI that exists on the work plane. The
  /// personal path logs and falls back to the local path; a team seat has no
  /// equivalent safe fallback (the desktop binary is not on the remote host),
  /// so an empty staged path fails the attach instead of spawning a missing
  /// executable.
  String _remoteMemberExecutable(AcpTeamLaunchStaging staged) {
    final remoteCli = staged.remoteCliPath.trim();
    if (remoteCli.isEmpty) {
      throw StateError('ACP remote member requires a staged remote CLI path');
    }
    return remoteCli;
  }

  /// TeamBus idle fires when the seat becomes prompt-ready: the first
  /// transition into [AcpChatPhase.idle], and each later turn whose [inTurn]
  /// falls while the phase stays idle. [AcpChatPhase.ended] does not fire.
  /// Later emits that stay idle with [inTurn] already false do not fire.
  /// [Cubit.close] closes the state stream and cancels this listener.
  /// Personal attach does not subscribe.
  void _listenForMemberIdle(
    ChatTab tab,
    String memberId,
    AcpChatRuntimeCubit cubit,
  ) {
    var previousPhase = cubit.state.phase;
    var previousInTurn = cubit.state.inTurn;
    cubit.stream.listen((state) {
      final wasPhase = previousPhase;
      final wasInTurn = previousInTurn;
      previousPhase = state.phase;
      previousInTurn = state.inTurn;
      if (state.phase == AcpChatPhase.ended) return;
      final enteredIdle =
          wasPhase != AcpChatPhase.idle && state.phase == AcpChatPhase.idle;
      final turnEnded =
          state.phase == AcpChatPhase.idle && wasInTurn && !state.inTurn;
      if (!enteredIdle && !turnEnded) return;
      appLogger.d(
        '[acp-attach] member idle member=$memberId session=${cubit.sessionId}',
      );
      tab.teamBus?.onMemberIdle(memberId);
    });
  }

  /// Starts any long-running host terminal resources the agent declares
  /// before the ACP process spawns, so Resource Manager can show them.
  ///
  /// Remote launches are skipped: the registry tracks local OS pids only.
  Future<void> _ensureHostedTerminalResources({
    required AgentId cli,
    required String executable,
    required bool remote,
  }) async {
    if (remote) return;
    final host = terminalResources;
    if (host == null) return;
    final specs =
        _executionCapabilities
            .capability<HostedTerminalResourceCapability>(cli)
            ?.hostedTerminalResources ??
        const <HostedTerminalResourceSpec>[];
    for (final spec in specs) {
      try {
        await host.ensureStarted(spec, executable: executable);
      } on Object catch (error, stackTrace) {
        appLogger.w(
          '[acp] hosted terminal resource ${spec.id} failed: $error',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  /// Package product defaults for a seat that has no stored selection.
  ///
  /// Read from the full app catalog, not the execution-only view: provider
  /// capabilities (which own these defaults) are host contributions.
  ///
  /// A persisted `ask` policy suppresses the `mode` default: the operator
  /// explicitly asked to be prompted, and a product default must not turn that
  /// into a bypassed seat. Other defaults (thinking level, …) still apply.
  Map<String, String> _preferenceDefaults(
    AgentId cli, {
    required LaunchSecurityPolicy policy,
  }) {
    final values = _host.cliRegistry
        .capability<AcpPreferenceDefaultsCapability>(cli)
        ?.preferredAcpValues;
    if (values == null) return const {};
    return visibleAcpPreferenceDefaults(
      values,
      fullAccess: policy == LaunchSecurityPolicy.fullAccess,
    );
  }

  AcpChatRuntimeCubit _cubit({
    required AppSession session,
    required AgentId cli,
    required bool personal,
    required String? memberId,
    required RuntimeTarget launchTarget,
    String launchProvider = '',
    String launchModel = '',
    String sessionMode = '',
    Map<String, String> sessionConfig = const {},
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    AcpSshLaunch? sshLaunch,
    AcpProxyRouteProbe? probeProxy,
    AcpProxyForwardOpener? openForward,
    String? remoteAdapterPath,
    AcpTurnCheckpoint? onTurnCheckpoint,
  }) {
    final remote = usesSshTransport(launchTarget.kind);
    final logger = AcpFrameLogger();
    final localFs = remote ? null : filesystemDisk(_storage.fs);
    final AcpSessionRuntimeApi runtime;
    final injectedRuntime = runtimeFactory?.call(logger: logger, tool: cli);
    if (injectedRuntime != null) {
      runtime = injectedRuntime;
    } else {
      final owner = packageRuntimeOwner;
      if (owner == null) {
        throw StateError(
          'ACP launch for ${cli.value} requires a package runtime owner',
        );
      }
      if (_executionCapabilities.capability<AcpCapability>(cli)
          is! api.PackageAcpExecutionCapability) {
        throw StateError(
          'ACP launch for ${cli.value} requires a '
          'PackageAcpExecutionCapability',
        );
      }
      final remoteTransport = remote
          ? AcpTransportByteTransport(
              acpStarterForTarget(
                launchTarget: launchTarget,
                sshLaunch: sshLaunch,
                probeProxy: probeProxy,
                openForward: openForward,
              )!,
            )
          : null;
      runtime = PackageAcpSessionRuntime(
        runtimeOwner: owner,
        logger: logger,
        sessionId: session.sessionId,
        memberId: personal ? session.sessionId : memberId!,
        transport: remote
            ? ExecutionTransport.sshExec
            : ExecutionTransport.localPipe,
        targetKind: remote ? WorkTargetKind.ssh : WorkTargetKind.local,
        transportOverride: remoteTransport,
        contentRouterFactory: _contentRouterFactory(cli, remote: remote),
        discoveredAdapterPath: remote
            ? ((_) => remoteAdapterPath?.trim() ?? '')
            : _host.discoveredAcpAdapterPath,
      );
    }
    return AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: session.sessionId,
      tool: cli,
      seatMemberId: personal ? AcpChatRuntimeCubit.acpMemberId : memberId!,
      launchProvider: launchProvider,
      launchModel: launchModel,
      sessionMode: sessionMode,
      sessionConfig: sessionConfig,
      preferenceDefaults: _preferenceDefaults(cli, policy: permissionPolicy),
      onSelectionChanged: acpSelectionPersister == null
          ? null
          : (selection) => acpSelectionPersister!(
              sessionId: session.sessionId,
              selection: selection,
              memberId: personal ? null : memberId,
            ),
      onUserActivity: touchUserActivity,
      attention: _host.agentAttentionCubit,
      seatLeases: switch (_host.seatLeaseCubit) {
        final SeatBackgroundLeasePort port => port,
        _ => null,
      },
      transcript: _transcript(
        session,
        cli: cli,
        memberId: memberId,
        personal: personal,
      ),
      agentSession: _agentSessionStore(
        session,
        memberId: memberId,
        personal: personal,
      ),
      backgroundTranscriptFactory: _backgroundTranscriptFactory(
        cli,
        remote: remote,
      ),
      onTurnCheckpoint: onTurnCheckpoint,
      backgroundLivenessFactory: _backgroundLivenessFactory(
        cli,
        remote: remote,
      ),
      // CLIs that report the end of a run they start themselves can hold the
      // seat lease through it instead of dropping it on the first resumed
      // output.
      holdsLeaseForOutOfTurnRun:
          _executionCapabilities
              .capability<AcpCapability>(cli)
              ?.translator
              .reportsOutOfTurnRunEnd ??
          false,
      toolBubbles: AcpToolBubbleAdapter.forAgent(
        mapper: _executionCapabilities.capability<AcpToolCallMapper>(cli),
        history: _executionCapabilities.capability<AiHistoryCapability>(cli),
      ),
      // `auth_required` from `session/new`: re-mint the launch lease through
      // the CLI's credential capability, then retry the launch once.
      authRecovery: (sessionId) async {
        final capability = _executionCapabilities
            .capability<SessionCredentialCapability>(cli);
        if (capability == null) return false;
        return capability.onAuthRequired(
          providerId: launchProvider.isNotEmpty ? launchProvider : 'xai',
          sessionId: sessionId,
        );
      },
      // ACP bypasses the PTY executable validator, so preflight the local cwd
      // here: a deleted project folder would otherwise surface as the same
      // ENOENT as a missing CLI.
      localDirectoryExists: localFs == null
          ? null
          : (path) async => (await localFs.stat(path)).isDirectory,
    )..ensureStrings(_host.acpChatStrings?.call(cli) ?? defaultAcpChatStrings);
  }

  AcpTurnCheckpoint? _turnCheckpointCallback({
    required AppSession session,
    required AgentId cli,
    required String? memberId,
    required RuntimeTarget launchTarget,
  }) {
    final policy = rewindPolicy;
    if (policy == null) return null;
    final eligibility = policy.evaluate(
      session: session,
      memberId: memberId,
      cli: cli,
      acp: true,
    );
    if (!eligibility.allowed) return null;
    final store = eligibility.store!;
    return (messageId, userMessageId, nativeSessionId) async {
      final gitDir = store.gitDir;
      final gate = rewindGate;
      Future<void> commit() async {
        try {
          await store.commitTurn(
            messageId: messageId,
            userMessageId: userMessageId,
            nativeSessionId: nativeSessionId,
            gate: gate,
          );
        } on RewindTurnSkipped {
          return;
        }
        gate?.noteHistoryChanged(session.sessionId);
      }

      if (gate == null) {
        await commit();
        return;
      }
      await gate.runSnapshot(gitDir, commit);
    };
  }

  /// Local agents write their transcript on this machine, so the out-of-turn
  /// watch can tail it instead of replaying the session over ACP. Remote
  /// (SSH / Termux) transcripts live on the work plane, which this watch does
  /// not read yet — those keep the `session/load` reconciliation.
  AcpBackgroundTranscriptSourceFactory? _backgroundTranscriptFactory(
    AgentId cli, {
    required bool remote,
  }) {
    if (remote) return null;
    final capability = _executionCapabilities
        .capability<AcpBackgroundTranscriptCapability>(cli);
    if (capability == null) return null;
    final fs = _storage.fs;
    return ({required String sessionToolDir, required String sessionId}) =>
        capability.createBackgroundTranscriptSource(
          fs: fs,
          sessionToolDir: sessionToolDir,
          sessionId: sessionId,
        );
  }

  AcpContentRouterFactory? _contentRouterFactory(
    AgentId cli, {
    required bool remote,
  }) {
    if (remote) return null;
    final capability = _executionCapabilities
        .capability<AcpContentRoutingCapability>(cli);
    if (capability == null) return null;
    final fs = _storage.fs;
    return ({
      required String sessionToolDir,
      required String sessionId,
      required String workingDirectory,
    }) => capability.createContentRouter(
      fs: fs,
      sessionToolDir: sessionToolDir,
      sessionId: sessionId,
      workingDirectory: workingDirectory,
    );
  }

  /// Same constraint as the transcript source: the agent's metadata lives on
  /// the machine the CLI runs on, so a remote seat keeps the replay watch.
  AcpBackgroundLivenessProbeFactory? _backgroundLivenessFactory(
    AgentId cli, {
    required bool remote,
  }) {
    if (remote) return null;
    final capability = _executionCapabilities
        .capability<AcpBackgroundLivenessCapability>(cli);
    if (capability == null) return null;
    final fs = _storage.fs;
    return ({required String sessionToolDir, required String sessionId}) =>
        capability.createBackgroundLivenessProbe(
          fs: fs,
          sessionToolDir: sessionToolDir,
          sessionId: sessionId,
        );
  }

  /// Personal spawner captured cwd before start; member start passes cwd
  /// separately, so the production spawner cwd is filled at start time.
  String _personalWorkingDirectory(AppSession session, Workspace? workspace) {
    final firstFolder = session.folders.isNotEmpty
        ? session.folders.first.path
        : '';
    if (firstFolder.trim().isNotEmpty) return firstFolder;
    return workspace?.firstFolderPath ?? '';
  }

  String _sessionToolDir(AppSession session, AgentId cli) {
    return _storage.context.layout.sessionRuntimeToolDir(
      session.workspaceId,
      session.sessionId,
      cli.value,
    );
  }

  String _memberSessionToolDir(
    AppSession session,
    AgentId cli,
    String stagedDir,
  ) {
    final staged = stagedDir.trim();
    if (staged.isNotEmpty) return staged;
    return _sessionToolDir(session, cli);
  }

  Future<Map<String, String>> _personalLaunchEnv(
    AppSession session,
    SessionConnectJob job,
    Workspace? workspace,
    RuntimeTarget launchTarget, {
    MemberAgentStatusEndpoint? agentStatus,
    Map<String, Map<String, Object?>> extraMcpServers = const {},
  }) async {
    final resolved = workspace ?? job.workspace;
    if (resolved == null) {
      throw StateError('Simple session requires workspace');
    }
    final injected = preparePersonalContribution;
    if (injected != null) {
      return {
        'PATH': Platform.environment['PATH'] ?? '',
        ...await injected(session, resolved),
      };
    }
    return prepareAcpLaunchEnvironment(
      prepareSimpleConnect:
          ({
            required session,
            required workspace,
            required launchTarget,
            extraMcpServers,
            agentStatus,
          }) => _host.sessionConnect.prepareSimpleConnect(
            session: session,
            workspace: workspace,
            launchTarget: launchTarget,
            extraMcpServers: extraMcpServers,
            agentStatus: agentStatus,
          ),
      session: session,
      workspace: resolved,
      launchTarget: launchTarget,
      extraMcpServers: extraMcpServers,
      agentStatus: agentStatus,
    );
  }

  /// App-owned extra MCP for a personal ACP seat: catalog, team-composer, and
  /// session SSH, composed exactly like the PTY simple-connect path.
  ///
  /// Returns empty when the loopback gateway is unavailable (unwired shells or
  /// tests), so attach never fails on a missing gateway.
  Map<String, Map<String, Object?>> _personalExtraMcp({
    required AppSession session,
    required Workspace workspace,
    required AgentId cli,
    required RuntimeTarget launchTarget,
    required MemberAgentStatusEndpoint? agentStatus,
  }) {
    final TeammateBusMcpGatewayPort gateway;
    try {
      gateway = _host.teammateBusMcpGateway;
    } on Object {
      return const {};
    }
    try {
      return composeRuntimeExtraMcpServers(
        extra: const {},
        session: session,
        memberId: session.sessionId,
        cli: cli,
        launchKind: launchTarget.kind,
        cliRegistry: _host.cliRegistry,
        catalogEndpoint: gateway.catalogMcpEndpoint,
        composerEndpoint: gateway.teamComposerMcpEndpoint,
        isLocalNative: _storage.context.mode == StorageBackendMode.native,
        teamGenerationTokenIssuer: _host.teamGenerationTokenIssuer,
        agentStatus: agentStatus,
        workspace: workspace,
        sessionSshMcpEndpoint: gateway.sessionSshMcpEndpoint,
      );
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-personal] extra MCP compose failed '
        'session=${session.sessionId}: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return const {};
    }
  }

  /// Merges the CLI's declared agent-status env once the plugin is staged.
  Map<String, String> _withAgentStatusEnvironment(
    AgentId cli,
    bool agentStatusStaged,
    Map<String, String> env,
  ) {
    if (!agentStatusStaged) return env;
    final extra =
        _executionCapabilities
            .capability<AcpCapability>(cli)
            ?.agentStatusEnvironment ??
        const <String, String>{};
    return extra.isEmpty ? env : {...env, ...extra};
  }

  /// Resolve the opencode agent-status plugin endpoint for a terminal-less ACP
  /// seat, or null when the question bridge is unavailable.
  ///
  /// Local targets stamp the app-host gateway URL. Remote (SSH) targets would
  /// need a status-only reverse tunnel, which is not wired for ACP yet, so they
  /// skip the bridge (HTTP-only `question.*` events would never reach the app).
  Future<MemberAgentStatusEndpoint?> _resolveAcpAgentStatus({
    required AppSession session,
    required RuntimeTarget launchTarget,
    required String memberId,
    required AgentId cli,
    required bool skipPermissions,
  }) async {
    if (usesSshTransport(launchTarget.kind)) {
      appLogger.w(
        '[acp-agent-status] skip question bridge for remote seat '
        'session=${session.sessionId} member=$memberId',
      );
      return null;
    }
    TeammateBusMcpGatewayPort? gateway;
    try {
      gateway = _host.teammateBusMcpGateway;
    } on Object {
      // Test hosts / unwired app shells answer via noSuchMethod.
      gateway = null;
    }
    if (gateway == null) return null;
    try {
      await gateway.ensureStarted();
      gateway.registerAgentStatusSession(sessionId: session.sessionId);
      _host.agentStatusSeatLookup?.registerSeat(
        sessionId: session.sessionId,
        memberId: memberId,
        cli: cli,
        skipPermissions: skipPermissions,
      );
      return MemberAgentStatusEndpoint.local(
        gateway,
        sessionId: session.sessionId,
        questionsOnly: true,
      );
    } on Object catch (e, st) {
      // No responder → the caller must also keep the question tool off.
      appLogger.w(
        '[acp-agent-status] question bridge unavailable '
        'session=${session.sessionId} member=$memberId: $e',
        error: e,
        stackTrace: st,
      );
      return null;
    }
  }

  AcpTeamConnectPrepare _productionTeamPrepare(
    List<String> additionalDirectories,
  ) {
    return ({
      required session,
      required team,
      required member,
      required workspace,
      required launchTarget,
      required workingDirectory,
      extraMcpServers,
      agentStatus,
    }) {
      return _host.sessionConnect.prepareTeamConnect(
        session: session,
        team: team,
        member: member,
        memberBinding: session.bindingFor(member.id),
        workspace: workspace,
        launchTarget: launchTarget,
        workingDirectory: workingDirectory,
        additionalDirectories: additionalDirectories,
        extraMcpServers: extraMcpServers,
        agentStatus: agentStatus,
      );
    };
  }

  RuntimeTarget _memberLaunchTarget(
    AppSession session,
    Workspace? workspace,
    String memberId,
  ) {
    if (prepareTeamConnect != null) {
      final id = session.memberTargets[memberId]?.trim();
      if (id == null || id.isEmpty) return RuntimeTarget.local();
      return RuntimeTarget(id: id, label: id);
    }
    if (workspace == null) return RuntimeTarget.local();
    return launchWorkTarget(session, memberId: memberId);
  }

  Future<SshMemberSession> _memberSshSession({
    required ChatTab tab,
    required AppSession session,
    required RuntimeTarget launchTarget,
    required String key,
  }) async {
    final existing = tab.sshSessions[key];
    if (existing != null) return existing;
    final factory = _host.shellFactory.sshClientFactory;
    final profile = _host.shellFactory.profileFor(launchTarget);
    if (factory == null || profile == null) {
      throw StateError(
        'ACP remote session requires an SSH profile and client factory',
      );
    }
    final opened = await SshMemberSession.open(factory, profile);
    tab.attachSshSession(key, opened);
    return opened;
  }

  Future<RemoteBusBinding> _bindMixedRemoteBus({
    required ChatTab tab,
    required AppSession session,
    required RuntimeTarget launchTarget,
    required TeamMemberConfig member,
    required AgentId cli,
    required SshMemberSession memberSession,
  }) async {
    final setup = _host.remoteBusSetup;
    if (setup == null) {
      throw StateError(
        'remoteBusSetup is not wired for a remote mixed ACP seat',
      );
    }
    final workCtx = await _host.lifecycle.resolveWorkContextForTargetId(
      launchTarget.id,
    );
    final arch = archFromUname(await memberSession.run('uname -m'));
    return setup
        .mountAndBindMixed(
          tab: tab,
          memberId: member.id,
          cli: cli,
          memberSession: memberSession,
          gateway: _host.teammateBusMcpGateway,
          storageFs: workCtx.fs,
          arch: arch,
        )
        .timeout(const Duration(seconds: 45));
  }

  Future<Map<String, Map<String, Object?>>> _productionExtraMcp({
    required ChatTab tab,
    required AppSession session,
    required TeamProfile? team,
    required TeamMemberConfig member,
    required AgentId cli,
    required RuntimeTarget launchTarget,
    required Workspace workspace,
    RemoteBusBinding? mixedRemoteBinding,
  }) async {
    final gateway = _host.teammateBusMcpGateway;
    await gateway.ensureStarted();
    final mixedBus =
        team?.teamMode == TeamMode.mixed &&
        tab.teamBus != null &&
        gateway.isSessionRegistered(session.sessionId);
    final isLocalNative = _storage.context.mode == StorageBackendMode.native;
    final busExtra = <String, Map<String, Object?>>{
      if (mixedBus)
        teammateBusMcpServerName: resolveMemberBusMcpTransportConfig(
          cliRegistry: _host.cliRegistry,
          endpoint: gateway.mcpEndpoint,
          sessionId: session.sessionId,
          memberId: member.id,
          cli: cli,
          isLocalNative: isLocalNative,
          remoteBinding: mixedRemoteBinding,
        ),
    };
    return composeRuntimeExtraMcpServers(
      extra: busExtra,
      session: session,
      memberId: member.id,
      cli: cli,
      launchKind: launchTarget.kind,
      cliRegistry: _host.cliRegistry,
      catalogEndpoint: gateway.catalogMcpEndpoint,
      composerEndpoint: gateway.teamComposerMcpEndpoint,
      isLocalNative: isLocalNative,
      teamGenerationTokenIssuer: _host.teamGenerationTokenIssuer,
      mixedRemoteBinding: mixedRemoteBinding,
      workspace: workspace,
      sessionSshMcpEndpoint: gateway.sessionSshMcpEndpoint,
    );
  }

  AcpChatTranscriptWriter _transcript(
    AppSession session, {
    required AgentId cli,
    required String? memberId,
    required bool personal,
  }) {
    return AcpChatTranscriptWriter(
      fs: _storage.fs,
      path: _storage.context.layout.pathContext.join(
        _storage.context.layout.workspace.sessionRuntimeDir(
          session.workspaceId,
          session.sessionId,
        ),
        acpTranscriptFileName(memberId: memberId, personal: personal),
      ),
      // Only CLIs with an ACP usage-log capability sink samples; leaving it
      // unwired elsewhere avoids dead I/O on every other ACP chat.
      usagePath:
          _executionCapabilities.capability<AcpUsageLogCapability>(cli) == null
          ? null
          : _storage.context.layout.pathContext.join(
              _storage.context.layout.sessionRuntimeToolDir(
                session.workspaceId,
                session.sessionId,
                cli.value,
                memberId: memberId,
              ),
              'acp-usage.jsonl',
            ),
    );
  }

  AcpAgentSessionStore _agentSessionStore(
    AppSession session, {
    required String? memberId,
    required bool personal,
  }) {
    return AcpAgentSessionStore(
      fs: _storage.fs,
      path: _storage.context.layout.pathContext.join(
        _storage.context.layout.workspace.sessionRuntimeDir(
          session.workspaceId,
          session.sessionId,
        ),
        acpAgentSessionFileName(memberId: memberId, personal: personal),
      ),
    );
  }
}
