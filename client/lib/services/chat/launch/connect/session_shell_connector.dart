import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:uuid/uuid.dart';

import '../../session/chat_tab_store.dart';
import '../../session/chat_tab.dart';
import '../session_launch_host.dart';
import '../../../../models/app_session.dart';
import '../../../../models/member_instance.dart';
import '../../../../models/member_remote_provision_progress.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show ExecutionTransport;
import '../../../../models/session_member_binding.dart';
import '../../../../models/workspace.dart';
import '../../../../models/workspace_launch_context.dart';
import '../../../../repositories/session_repository.dart';
import '../../runtime/runtime_extra_mcp_servers.dart';
import '../../../../models/install_job/install_cancel_policy.dart';
import '../../../../models/install_job/install_job_key.dart';
import '../../../../models/install_job/install_job_scope.dart';
import '../../../../models/install_job/install_job_spec.dart';
import '../../../cli/preset_resolver.dart';
import 'connect_shell_result.dart';
import 'launch_command_builder.dart';
import '../session/session_persistence_writer.dart';
import 'session_shell_connect_port.dart';
import '../../team_bus/mcp/member_bus_mcp_transport_resolver.dart';
import '../session/seat_launch_config.dart';
import '../session/remote_ssh_launch_constraints.dart';
import '../../../ssh/ssh_member_session.dart';
import '../../../agent_status/member_agent_status_endpoint_resolver.dart';
import '../../team_bus/remote/remote_member_bus_setup.dart';
import '../../../terminal/terminal_session.dart';
import '../../../terminal/terminal_theme_for_launch.dart';
import '../../../agent_runtime/production_seat_connector.dart';
import '../../../agent_runtime/production_tui_session_runtime.dart';
import '../../../../utils/logging/logger.dart';

export '../../runtime/runtime_extra_mcp_servers.dart';

typedef TermuxWorkOpsBlockResolver = String? Function(RuntimeTarget target);

/// Hooks [SessionShellConnector] delegates back to [SessionLaunchService].
abstract interface class SessionShellConnectorDelegate {
  WorkspaceLaunchContext launchContextFor(AppSession session);

  Future<ConnectShellResult?> lifecycleGateBeforeAttach({
    required TeamProfile team,
    required TeamMemberConfig member,
    required AppSession session,
    required String sessionId,
    required bool teamBusInstalled,
    String? remoteMemberKeyForRollback,
    Map<String, Map<String, Object?>>? extraMcpServers,
  });

  void cancelLifecycleConnectRetry(String sessionId, String memberId);

  void Function(String line)? autoRenameOnFirstPrompt(String sessionId);

  void Function(String line)? autoTouchOnEveryPrompt(String sessionId);
}

/// Attaches a member shell after launch prep, lifecycle gating, and SSH/bus setup.
class SessionShellConnector implements SessionShellConnectPort {
  SessionShellConnector(
    this._host,
    this._delegate, {
    required SessionPersistenceWriter persister,
    required bool Function() isLocalNative,
    Uuid? uuid,
    TermuxWorkOpsBlockResolver? termuxWorkOpsBlockFor,
    PackageTuiRuntimeOwner? packageRuntimeOwner,
  }) : _persister = persister,
       _isLocalNative = isLocalNative,
       _uuid = uuid ?? const Uuid(),
       _termuxWorkOpsBlockFor = termuxWorkOpsBlockFor,
       _packageRuntimeOwner = packageRuntimeOwner;

  final SessionLaunchHost _host;
  final SessionShellConnectorDelegate _delegate;

  /// Session-row / snapshot writes. Owned by the session domain, not the
  /// connector — see [SessionPersistenceWriter].
  final SessionPersistenceWriter _persister;

  final bool Function() _isLocalNative;
  final Uuid _uuid;
  final TermuxWorkOpsBlockResolver? _termuxWorkOpsBlockFor;
  final PackageTuiRuntimeOwner? _packageRuntimeOwner;

  ChatTabStore get _tabStore => _host.tabStore;

  bool connectShellStillValid({
    required String sessionId,
    required TerminalSession shell,
  }) {
    if (_host.isClosed) return false;
    if (_tabStore.getOpenTabBySessionId(sessionId) == null) return false;
    if (shell.isDisposed) return false;
    return true;
  }

  void abortConnectShellIfStale({
    required String sessionId,
    required TerminalSession shell,
    required String reason,
    String? remoteMemberKey,
  }) {
    if (_host.isClosed) return;
    if (connectShellStillValid(sessionId: sessionId, shell: shell)) return;
    appLogger.d(
      '[session-launch] connectShell aborted session=$sessionId '
      'reason=$reason',
    );
    if (remoteMemberKey != null) {
      unawaited(
        _tabStore
            .getOpenTabBySessionId(sessionId)
            ?.closeMemberRemotePlane(remoteMemberKey),
      );
    }
    if (_host.isSessionConnecting(sessionId)) {
      _host.finishSessionConnect(sessionId);
    }
  }

  /// Releases the temporary remote plane and, when requested, surfaces the
  /// original attach failure caught by the owning connection executor.
  @override
  Future<void> cleanupAfterFailure({
    required String sessionId,
    required String memberId,
    required Object error,
    required StackTrace stackTrace,
    required bool reportFailure,
  }) async {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    try {
      await tab?.closeMemberRemotePlane(memberId);
    } on Object catch (cleanupError, cleanupStackTrace) {
      appLogger.e(
        '[session-launch] remote plane cleanup failed '
        'session=$sessionId member=$memberId',
        error: cleanupError,
        stackTrace: cleanupStackTrace,
      );
    }
    if (!reportFailure) return;
    _host.failSessionConnect(
      sessionId,
      'Failed to connect session: $error',
      error: error,
      stackTrace: stackTrace,
    );
  }

  @override
  Future<ConnectShellResult> connect({
    required String sessionId,
    required AppSession session,
    required TerminalSession shell,
    SessionRepository? repo,
    required bool launched,
    TeamProfile? team,
    TeamMemberConfig? member,
    Workspace? workspace,
  }) async {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) {
      appLogger.d(
        '[session-launch] connectShell aborted session=$sessionId '
        'reason=missing_tab',
      );
      return ConnectShellResult.failed;
    }
    var connectSession = tab.persistedSession ?? session;
    final isPersonal = connectSession.sessionTeam.trim().isEmpty;
    final memberLabel = isPersonal
        ? connectSession.sessionId
        : (member?.id ?? '');
    appLogger.d(
      '[session-launch] connectShell start '
      'session=${tab.sessionId} member=$memberLabel personal=$isPersonal '
      'launched=$launched',
    );
    if (!isPersonal && (team == null || member == null)) {
      appLogger.d(
        '[session-launch] connectShell aborted session=${tab.sessionId} '
        'reason=missing_team_or_member',
      );
      _host.failSessionConnect(
        tab.sessionId,
        'Team session requires team and member to connect.',
      );
      return ConnectShellResult.failed;
    }

    if (team != null && !_teamSessionPersistedEnough(connectSession)) {
      final waited = await _waitForPersistedTeamSession(tab);
      if (waited != null) connectSession = waited;
    }

    if (team != null) {
      if (connectSession.cliTeamName.isEmpty) {
        appLogger.d(
          '[session-launch] connectShell aborted session=${tab.sessionId} '
          'reason=missing_cli_team_name',
        );
        _host.failSessionConnect(
          tab.sessionId,
          'Session is missing CLI team identity (cliTeamName). '
          'Create a new team session.',
        );
        return ConnectShellResult.failed;
      }
      if (!connectSession.sessionId.startsWith('local-') &&
          connectSession.members.isEmpty) {
        appLogger.d(
          '[session-launch] connectShell aborted session=${tab.sessionId} '
          'reason=missing_member_bindings',
        );
        _host.failSessionConnect(
          tab.sessionId,
          'Session is missing member task bindings. Create a new team session.',
        );
        return ConnectShellResult.failed;
      }
    }

    var activeSession = connectSession;
    final SessionMemberBinding? binding = team != null && member != null
        ? await _resolveMemberBinding(
            session: activeSession,
            team: team,
            member: member,
            tab: tab,
            repo: repo,
          )
        : null;

    if (!connectShellStillValid(sessionId: sessionId, shell: shell)) {
      abortConnectShellIfStale(
        sessionId: sessionId,
        shell: shell,
        reason: 'tab_or_shell_gone_after_member_binding',
      );
      return ConnectShellResult.aborted;
    }

    final launchMember = member;
    final rosterMemberId = binding?.rosterMemberId;
    final launchTarget = _host.lifecycle.launchWorkTarget(
      _delegate.launchContextFor(activeSession),
      memberId: isPersonal ? null : (rosterMemberId ?? launchMember?.id),
    );
    final launchCli = isPersonal
        ? activeSession.simpleIdentity.cli
        : sessionMemberLaunchCli(
            session: activeSession,
            team: team!,
            member: launchMember!,
            globalPresets: _host.lifecycle.globalPresets,
          );
    final preflightMemberId = isPersonal
        ? activeSession.sessionId
        : (rosterMemberId ?? launchMember!.id);

    final sshMemberKey = preflightMemberId;
    String? remoteMemberKeyForRollback;
    try {
      final memberSshSession = await _beginRemoteMemberSshSession(
        tab: tab,
        memberKey: sshMemberKey,
        launchTarget: launchTarget,
      );
      if (memberSshSession != null) {
        remoteMemberKeyForRollback = sshMemberKey;
      }
      shell.sshMemberSession = memberSshSession;

      appLogger.d(
        '[session-launch] launch target resolved '
        'session=${tab.sessionId} member=$preflightMemberId '
        'cli=${launchCli.value} target=${launchTarget.kind.name} '
        'targetId=${launchTarget.id}',
      );

      final termuxBlock = _termuxWorkOpsBlockFor?.call(launchTarget);
      if (termuxBlock != null) {
        appLogger.d(
          '[session-launch] connectShell aborted session=${tab.sessionId} '
          'reason=termux_disconnected',
        );
        _host.failSessionConnect(tab.sessionId, termuxBlock);
        return ConnectShellResult.failed;
      }

      final mixedBus =
          team != null &&
          launchMember != null &&
          team.teamMode == TeamMode.mixed &&
          tab.teamBus != null &&
          _host.teammateBusMcpGateway.isSessionRegistered(
            activeSession.sessionId,
          );
      RemoteBusBinding? remoteBinding;
      String? remoteCliPath;
      PreparedSeatLaunch launch;
      final launchWarnings = <SessionHomeWarning>[];
      MemberAgentStatusEndpoint? agentStatus;
      late final Map<String, Map<String, Object?>> extraMcpServers;

      if (isPersonal) {
        if (workspace == null) {
          _host.failSessionConnect(
            tab.sessionId,
            'Simple session requires workspace to connect.',
          );
          return ConnectShellResult.failed;
        }
        agentStatus = await _resolveAgentStatusForSeat(
          tab: tab,
          sessionId: activeSession.sessionId,
          memberId: activeSession.sessionId,
          launchTarget: launchTarget,
          launchCli: launchCli,
          memberSshSession: memberSshSession,
          mixedRemoteBinding: null,
          launchWarnings: launchWarnings,
        );
        final progressMemberId = activeSession.sessionId;
        extraMcpServers = _extraMcpServersWithCatalog(
          extra: const {},
          session: activeSession,
          memberId: activeSession.sessionId,
          cli: launchCli,
          launchKind: launchTarget.kind,
          mixedRemoteBinding: null,
          agentStatus: agentStatus,
          workspace: workspace,
        );
        final connectResult = await _prepareConnectWithProvisionUi(
          tab: tab,
          memberId: progressMemberId,
          launchTarget: launchTarget,
          prepare: (onProgress) => _host.sessionConnect.prepareSimpleConnect(
            session: activeSession,
            workspace: workspace,
            launchTarget: launchTarget,
            extraMcpServers: extraMcpServers,
            agentStatus: agentStatus,
            onProvisionProgress: onProgress,
          ),
        );
        activeSession = await _persister.syncFollowedPresetOnConnect(
          session: activeSession,
          isPersonal: true,
          memberId: activeSession.sessionId,
        );
        launch = connectResult.launch;
        remoteCliPath = connectResult.remoteCliPath;
        launchWarnings.addAll(connectResult.warnings);
      } else {
        if (mixedBus && memberSshSession != null) {
          appLogger.d(
            '[session-launch] mixed bus remote setup start '
            'session=${tab.sessionId} member=$preflightMemberId',
          );
          final setup = _host.remoteBusSetup;
          if (setup != null) {
            remoteBinding = await _bindMixedRemoteBus(
              tab: tab,
              memberId: preflightMemberId,
              launchCli: launchCli,
              launchTarget: launchTarget,
              memberSshSession: memberSshSession,
              setup: setup,
            );
          } else {
            launchWarnings.add(
              const SessionHomeWarning.unavailable(
                diagnosticCode: 'remote_bus_binding_unavailable',
              ),
            );
          }
        }
        agentStatus = await _resolveAgentStatusForSeat(
          tab: tab,
          sessionId: activeSession.sessionId,
          memberId: preflightMemberId,
          launchTarget: launchTarget,
          launchCli: launchCli,
          memberSshSession: memberSshSession,
          mixedRemoteBinding: remoteBinding,
          launchWarnings: launchWarnings,
        );
        final memberWork = activeSession.workDirsForMember(
          rosterMemberId ?? launchMember!.id,
          folders: _delegate.launchContextFor(activeSession).folderCatalog,
          usesPosixPaths: _host.lifecycle.storage.usesPosixPaths,
        );
        final progressMemberId = launchMember!.id;
        extraMcpServers = _extraMcpServersWithCatalog(
          extra: mixedBus
              ? {
                  teammateBusMcpServerName: resolveMemberBusMcpTransportConfig(
                    cliRegistry: _host.cliRegistry,
                    endpoint: _host.teammateBusMcpGateway.mcpEndpoint,
                    sessionId: activeSession.sessionId,
                    memberId: launchMember.id,
                    cli: sessionMemberLaunchCli(
                      session: activeSession,
                      team: team,
                      member: launchMember,
                      globalPresets: _host.lifecycle.globalPresets,
                    ),
                    isLocalNative: _isLocalNative(),
                    remoteBinding: remoteBinding,
                  ),
                }
              : const {},
          session: activeSession,
          memberId: launchMember.id,
          cli: launchCli,
          launchKind: launchTarget.kind,
          mixedRemoteBinding: remoteBinding,
          agentStatus: agentStatus,
          workspace: workspace,
        );
        final connectResult = await _prepareConnectWithProvisionUi(
          tab: tab,
          memberId: progressMemberId,
          launchTarget: launchTarget,
          prepare: (onProgress) => _host.sessionConnect.prepareTeamConnect(
            session: activeSession,
            team: team!,
            member: launchMember,
            memberBinding: binding,
            workspace: workspace,
            launchTarget: launchTarget,
            workingDirectory: memberWork.workingDirectory,
            additionalDirectories: memberWork.addDirs,
            extraMcpServers: extraMcpServers,
            busIdle: mixedBus
                ? switch (remoteBinding) {
                    final binding? => MemberBusIdleEndpoint.remote(binding),
                    null when !usesSshTransport(launchTarget.kind) =>
                      MemberBusIdleEndpoint.local(
                        _host.teammateBusMcpGateway,
                        sessionId: activeSession.sessionId,
                      ),
                    null => null,
                  }
                : null,
            agentStatus: agentStatus,
            onProvisionProgress: onProgress,
          ),
        );
        activeSession = await _persister.syncFollowedPresetOnConnect(
          session: activeSession,
          isPersonal: false,
          memberId: preflightMemberId,
          lockedCli: launchCli,
        );
        launch = connectResult.launch;
        remoteCliPath = connectResult.remoteCliPath;
        launchWarnings.addAll(connectResult.warnings);
      }

      final agentStatusSeatMemberId = isPersonal
          ? activeSession.sessionId
          : preflightMemberId;

      if (!connectShellStillValid(sessionId: sessionId, shell: shell)) {
        abortConnectShellIfStale(
          sessionId: sessionId,
          shell: shell,
          reason: 'tab_or_shell_gone_after_prepare_connect',
          remoteMemberKey: remoteMemberKeyForRollback,
        );
        return ConnectShellResult.aborted;
      }

      if (team != null && member != null) {
        final gateStop = await _delegate.lifecycleGateBeforeAttach(
          team: team,
          member: member,
          session: activeSession,
          sessionId: sessionId,
          teamBusInstalled: tab.teamBus != null,
          remoteMemberKeyForRollback: remoteMemberKeyForRollback,
          extraMcpServers: extraMcpServers,
        );
        if (gateStop != null) {
          remoteMemberKeyForRollback = null;
          return gateStop;
        }
      }

      if (usesSshTransport(launchTarget.kind)) {
        final injectRootSandboxEnv = await _host.isWorkspaceRootSandboxEnvOptIn(
          activeSession.workspaceId,
        );
        launch = await applyRemoteSshLaunchConstraints(
          launch: launch,
          memberTarget: launchTarget,
          memberSession: memberSshSession,
          profile: _host.shellFactory.profileFor(launchTarget),
          injectRootSandboxEnv: injectRootSandboxEnv,
        );
      }

      if (!connectShellStillValid(sessionId: sessionId, shell: shell)) {
        abortConnectShellIfStale(
          sessionId: sessionId,
          shell: shell,
          reason: 'tab_or_shell_gone_after_ssh_constraints',
          remoteMemberKey: remoteMemberKeyForRollback,
        );
        return ConnectShellResult.aborted;
      }

      // After SSH constraints may transform the security policy for root.
      final skipPermissions =
          launch.launchContext.launchSecurityPolicy.requiresDangerousExecution;
      _registerAgentStatusSeat(
        sessionId: activeSession.sessionId,
        memberId: agentStatusSeatMemberId,
        cli: launchCli,
        skipPermissions: skipPermissions,
        agentStatus: agentStatus,
      );

      final plan = launch.config;
      appLogger.d(
        '[session-launch] launch plan ready '
        'session=${tab.sessionId} member=$memberLabel '
        'resume=${plan.resume} create=${plan.createSessionId ?? ''} '
        'resumeId=${plan.resumeSessionId ?? ''} warnings=${plan.warnings.length}',
      );
      final configDir = plan.memberConfigDir.trim();
      if (configDir.isNotEmpty && member != null) {
        tab.memberConfigDirs[member.id] = configDir;
        tab.memberToolConfigDir = configDir;
      }
      _host.emitLaunchWarnings([
        ...launchWarnings,
        ...plan.warnings,
      ], agentId: launchCli);
      await _persister.persistNativeSessionId(
        session: activeSession,
        binding: binding,
        plan: plan,
        repo: repo,
      );

      if (!connectShellStillValid(sessionId: sessionId, shell: shell)) {
        abortConnectShellIfStale(
          sessionId: sessionId,
          shell: shell,
          reason: 'tab_or_shell_gone_after_persist_native_id',
          remoteMemberKey: remoteMemberKeyForRollback,
        );
        return ConnectShellResult.aborted;
      }

      final memberWork = activeSession.workDirsForMember(
        isPersonal ? null : binding?.rosterMemberId,
        folders: _delegate.launchContextFor(activeSession).folderCatalog,
        usesPosixPaths: _host.lifecycle.storage.usesPosixPaths,
      );
      appLogger.d(
        '[session-launch] shell.connect '
        'session=${tab.sessionId} member=$memberLabel '
        'cwd=${memberWork.workingDirectory} addDirs=${memberWork.addDirs.length}',
      );
      // Background members never hit workbench theme sync before spawn; apply
      // here so COLORFGBG matches the embedded light/dark (Claude theme: auto).
      final launchTheme = _host.resolveTerminalThemeForLaunch();
      if (launchTheme != null) {
        applyShellTerminalThemeForLaunch(shell, launchTheme);
      }
      final tuiSeatKey = agentStatusSeatMemberId;
      await tab.detachTuiRuntime(tuiSeatKey)?.close();
      final remoteTui = usesSshTransport(launchTarget.kind);
      final usePackageTui =
          _packageRuntimeOwner != null &&
          configDir.isNotEmpty &&
          _host.cliRegistry.capability<TerminalBehaviorCapability>(launchCli)
              is PackageTuiExecutionCapability;
      final tuiRuntime = usePackageTui
          ? (ProductionTuiSessionRuntime(
              runtimeOwner: _packageRuntimeOwner,
              shell: shell,
              agentId: launchCli,
              sessionId: activeSession.sessionId,
              memberId: tuiSeatKey,
              configDirectory: configDir,
              transport: remoteTui
                  ? ExecutionTransport.sshPty
                  : ExecutionTransport.localPty,
              securityPolicy: launch.launchContext.launchSecurityPolicy,
              resumeSessionId: plan.resumeSessionId,
            )..prepare())
          : null;
      var connectStarted = false;
      var connectFinished = false;
      void onProcessStarted() {
        if (connectStarted) return;
        connectStarted = true;
        if (team != null && member != null) {
          _delegate.cancelLifecycleConnectRetry(tab.sessionId, member.id);
          tab.teamBus?.markMemberRunning(member.id);
          _host.memberMaterializer.markMemberReady(tab.sessionId, member.id);
        } else if (isPersonal) {
          final personalMemberId = tab.selectedMemberId.trim();
          if (personalMemberId.isNotEmpty) {
            _host.memberMaterializer.markMemberReady(
              tab.sessionId,
              personalMemberId,
            );
          }
        }
        _host.clearLaunchError(tab.sessionId);
        _host.updateTabRunning(tab.sessionId);
        final r = repo ?? _host.sessionRepository;
        if (r != null && !activeSession.sessionId.startsWith('local-')) {
          unawaited(
            _persister
                .persistSessionStarted(activeSession.sessionId, repo: r)
                .onError(
                  (e, st) => appLogger.w(
                    '[session] persist after start failed: $e',
                    error: e,
                    stackTrace: st,
                  ),
                ),
          );
        }
      }

      void finishConnect() {
        if (connectFinished) return;
        connectFinished = true;
        _host.finishSessionConnect(tab.sessionId);
      }

      final launchCommand = LaunchCommandBuilder.prepareTuiLaunchCommand(
        executionCapabilities: _host.executionCapabilities,
        cliRegistry: _host.cliRegistry,
        executable: shell.executable,
        launchContext: launch.launchContext,
        workingDirectory: memberWork.workingDirectory,
        executableOverride: remoteCliPath,
        fixedSessionId: plan.createSessionId,
        resumeSessionId: plan.resumeSessionId,
        extraEnvironment: plan.env.isEmpty ? null : plan.env,
        parseExecutable: shell.parseExecutable,
      );
      shell.connect(
        workingDirectory: memberWork.workingDirectory,
        launchCommand: launchCommand,
        busUserInputRouting: team != null && member != null
            ? _host.teamBus.busUserInputRouting(tab, team, member)
            : null,
        onFirstUserLineSubmitted: _delegate.autoRenameOnFirstPrompt(
          activeSession.sessionId,
        ),
        onEveryUserLineSubmitted: _delegate.autoTouchOnEveryPrompt(
          activeSession.sessionId,
        ),
        observation: TerminalObservationAttach(
          sessionId: activeSession.sessionId,
          memberId: agentStatusSeatMemberId,
          cli: launchCli,
          attention: _host.agentAttentionCubit,
          skipPermissions: () => skipPermissions,
        ),
        onProcessFailed: (message) {
          if (remoteMemberKeyForRollback != null) {
            unawaited(tab.closeMemberRemotePlane(remoteMemberKeyForRollback));
          }
          // Non-zero exit (crash / interrupt) never fires a CLI `Stop` done
          // hook; without this the agent-status seat keeps the session lit as
          // working until the stale TTL, exactly like [onProcessExited] clears
          // on a clean exit.
          _host.clearAgentStatusSeat(
            sessionId: activeSession.sessionId,
            memberId: agentStatusSeatMemberId,
          );
          _host.failSessionConnect(tab.sessionId, message);
        },
        onProcessExited: () {
          final current = tab.detachTuiRuntime(tuiSeatKey);
          if (identical(current, tuiRuntime)) {
            unawaited(tuiRuntime?.close() ?? Future<void>.value());
          }
          _host.clearAgentStatusSeat(
            sessionId: activeSession.sessionId,
            memberId: agentStatusSeatMemberId,
          );
          _host.updateTabRunning(tab.sessionId);
        },
        onProcessStarted: () {
          onProcessStarted();
          if (tuiRuntime == null) finishConnect();
        },
      );
      if (tuiRuntime != null) {
        final spawn = shell.preparedSpawn;
        if (spawn == null) {
          await tuiRuntime.close();
          return ConnectShellResult.attached;
        }
        tab.attachTuiRuntime(tuiSeatKey, tuiRuntime);
        try {
          await tuiRuntime.start(spawn);
          if (!shell.isConnected) {
            throw StateError('TUI process exited before package seat startup');
          }
          onProcessStarted();
          finishConnect();
        } on Object {
          tab.detachTuiRuntime(tuiSeatKey);
          await tuiRuntime.close();
          shell.disconnect();
          rethrow;
        }
      }
      remoteMemberKeyForRollback = null;
      return ConnectShellResult.attached;
    } on Object catch (e, st) {
      if (remoteMemberKeyForRollback != null) {
        await tab.closeMemberRemotePlane(remoteMemberKeyForRollback);
      }
      appLogger.e(
        '[session-launch] connectShell failed session=${tab.sessionId} '
        'member=$memberLabel: $e',
        error: e,
        stackTrace: st,
      );
      _host.failSessionConnect(tab.sessionId, 'Failed to connect session: $e');
      return ConnectShellResult.failed;
    }
  }

  Future<SessionMemberBinding> _resolveMemberBinding({
    required AppSession session,
    required TeamProfile team,
    required TeamMemberConfig member,
    required ChatTab tab,
    SessionRepository? repo,
  }) async {
    final type = _memberTypeForCliLock(team, member);
    final locked = memberLaunchCli(
      team: team,
      member: type,
      globalPresets: _host.lifecycle.globalPresets,
    );
    final r = repo ?? _host.sessionRepository;
    final isLocal = session.sessionId.startsWith('local-');
    if (r != null && !isLocal) {
      return r.ensureMemberBinding(
        session.sessionId,
        member.id,
        typeId: type.id,
        cli: locked,
        workspaceId: session.workspaceId,
      );
    }
    final existing = session.bindingFor(member.id);
    if (existing != null) return existing;
    final binding = SessionMemberBinding(
      rosterMemberId: member.id,
      typeId: type.id,
      taskId: _uuid.v4(),
      cli: locked,
    );
    tab.persistedSession = session.copyWith(
      members: [...session.members, binding],
    );
    return binding;
  }

  /// Resolve the roster **type** for append-time CLI lock (not a pod instance).
  TeamMemberConfig _memberTypeForCliLock(
    TeamProfile team,
    TeamMemberConfig member,
  ) {
    for (final type in team.members) {
      if (type.id == member.id) return type;
    }
    for (final inst in expandTeamRoster(team.members)) {
      if (inst.instanceId == member.id) return inst.type;
    }
    return member;
  }

  bool _teamSessionPersistedEnough(AppSession session) {
    if (session.cliTeamName.trim().isEmpty) return false;
    if (session.sessionId.startsWith('local-')) return true;
    return session.members.isNotEmpty;
  }

  Future<AppSession?> _waitForPersistedTeamSession(
    ChatTab tab, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final persisted = tab.persistedSession;
      if (persisted != null && _teamSessionPersistedEnough(persisted)) {
        return persisted;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return tab.persistedSession;
  }

  Future<PreparedSeatConnect> _prepareConnectWithProvisionUi({
    required ChatTab tab,
    required String memberId,
    required RuntimeTarget launchTarget,
    required Future<PreparedSeatConnect> Function(
      void Function(CliInstallProgress progress)? onProgress,
    )
    prepare,
  }) async {
    final hostLabel = _provisionHostLabel(launchTarget);
    MemberRemoteProvisionProgress? latest;

    void reportMemberProgress(CliInstallProgress progress) {
      latest = MemberRemoteProvisionProgress(
        memberId: memberId,
        phase: progress.phase,
        detail: progress.detail,
        hostLabel: hostLabel,
      );
      _host.setMemberRemoteProvisionProgress(tab.sessionId, memberId, latest);
    }

    Future<PreparedSeatConnect> runPrepare(
      void Function(CliInstallProgress progress)? onProgress,
    ) async {
      try {
        final result = await prepare(onProgress);
        _host.setMemberRemoteProvisionProgress(tab.sessionId, memberId, null);
        return result;
      } on Object catch (e) {
        _host.setMemberRemoteProvisionProgress(
          tab.sessionId,
          memberId,
          (latest ??
                  MemberRemoteProvisionProgress(
                    memberId: memberId,
                    phase: CliInstallPhase.locatingExecutable,
                    detail: 'connecting',
                    hostLabel: hostLabel,
                  ))
              .copyWith(error: '$e'),
        );
        rethrow;
      }
    }

    if (!usesSshTransport(launchTarget.kind)) {
      return runPrepare(null);
    }

    final registry = _host.installJobRegistry;
    if (registry == null) {
      reportMemberProgress(
        const CliInstallProgress(
          phase: CliInstallPhase.locatingExecutable,
          detail: 'connecting',
        ),
      );
      return runPrepare(reportMemberProgress);
    }

    final profileId = launchTarget.sshProfileId ?? '';
    final scope = profileId.isEmpty
        ? const InstallJobScopeLocal()
        : InstallJobScopeSsh(profileId);
    final key = InstallJobKey(
      kind: InstallJobKind.cliExecutable,
      target: 'provision:${tab.sessionId}:$memberId',
      scope: scope,
    );

    return registry.enqueue(
      InstallJobSpec(
        key: key,
        title: hostLabel.isEmpty
            ? 'Provisioning remote environment'
            : 'Provisioning $hostLabel',
        workspaceId: tab.workspaceId.trim().isEmpty ? null : tab.workspaceId,
        cancelPolicy: InstallCancelPolicy.cooperative,
        historyMessageFor: (_) => hostLabel.isEmpty
            ? 'Remote environment ready'
            : 'Remote environment ready on $hostLabel',
        run: (ctx) async {
          void onProgress(CliInstallProgress progress) {
            final phaseLabel = switch (progress.phase) {
              CliInstallPhase.checkingNpm => 'Checking npm',
              CliInstallPhase.bootstrappingNode => 'Bootstrapping Node',
              CliInstallPhase.installingCli => 'Installing CLI',
              CliInstallPhase.locatingExecutable => 'Locating executable',
              CliInstallPhase.downloading => 'Downloading adapter',
              CliInstallPhase.extracting => 'Extracting adapter',
              CliInstallPhase.syncingRemoteWorkspace =>
                'Syncing remote workspace',
            };
            final detail = progress.detail?.trim();
            if (detail != null && detail.isNotEmpty) {
              ctx.reportPhase(phaseLabel, detail: detail);
            } else {
              ctx.reportPhase(phaseLabel);
            }
            reportMemberProgress(progress);
          }

          onProgress(
            const CliInstallProgress(
              phase: CliInstallPhase.locatingExecutable,
              detail: 'connecting',
            ),
          );
          return runPrepare(onProgress);
        },
      ),
    );
  }

  /// Work context + reverse tunnels for a mixed remote member.
  ///
  /// Times out so a hung `forwardRemote` / SFTP resolve cannot leave the
  /// member forever in `membersPendingConnect` (builder-1 symptom).
  Future<RemoteBusBinding> _bindMixedRemoteBus({
    required ChatTab tab,
    required String memberId,
    required AgentId launchCli,
    required RuntimeTarget launchTarget,
    required SshMemberSession memberSshSession,
    required RemoteMemberBusSetupPort setup,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    Future<RemoteBusBinding> run() async {
      appLogger.d(
        '[session-launch] mixed bus remote resolve-work-ctx '
        'session=${tab.sessionId} member=$memberId target=${launchTarget.id}',
      );
      final workCtx = await _host.lifecycle.resolveWorkContextForTargetId(
        launchTarget.id,
      );
      appLogger.d(
        '[session-launch] mixed bus remote uname '
        'session=${tab.sessionId} member=$memberId',
      );
      final arch = archFromUname(await memberSshSession.run('uname -m'));
      appLogger.d(
        '[session-launch] mixed bus remote bind '
        'session=${tab.sessionId} member=$memberId arch=$arch cli=${launchCli.value}',
      );
      final binding = await setup.mountAndBindMixed(
        tab: tab,
        memberId: memberId,
        cli: launchCli,
        memberSession: memberSshSession,
        gateway: _host.teammateBusMcpGateway,
        storageFs: workCtx.fs,
        arch: arch,
      );
      appLogger.d(
        '[session-launch] mixed bus remote setup ready '
        'session=${tab.sessionId} member=$memberId',
      );
      return binding;
    }

    try {
      return await run().timeout(timeout);
    } on TimeoutException {
      throw TimeoutException(
        'mixed bus remote setup timed out after ${timeout.inSeconds}s '
        '(member=$memberId target=${launchTarget.id}). Check remote '
        'AllowTcpForwarding / GatewayPorts and SSH connectivity.',
        timeout,
      );
    }
  }

  Map<String, Map<String, Object?>> _extraMcpServersWithCatalog({
    required Map<String, Map<String, Object?>> extra,
    required AppSession session,
    required String memberId,
    required AgentId cli,
    required RuntimeKind launchKind,
    required RemoteBusBinding? mixedRemoteBinding,
    required MemberAgentStatusEndpoint? agentStatus,
    required Workspace? workspace,
  }) => composeRuntimeExtraMcpServers(
    extra: extra,
    session: session,
    memberId: memberId,
    cli: cli,
    launchKind: launchKind,
    cliRegistry: _host.cliRegistry,
    catalogEndpoint: _host.teammateBusMcpGateway.catalogMcpEndpoint,
    composerEndpoint: _host.teammateBusMcpGateway.teamComposerMcpEndpoint,
    isLocalNative: _isLocalNative(),
    teamGenerationTokenIssuer: _host.teamGenerationTokenIssuer,
    mixedRemoteBinding: mixedRemoteBinding,
    agentStatus: agentStatus,
    workspace: workspace,
    sessionSshMcpEndpoint: _host.teammateBusMcpGateway.sessionSshMcpEndpoint,
  );

  /// Builds [MemberAgentStatusEndpoint] for a seat. Soft-fails status-only SSH
  /// tunnels (launch continues without attention).
  Future<MemberAgentStatusEndpoint?> _resolveAgentStatusForSeat({
    required ChatTab tab,
    required String sessionId,
    required String memberId,
    required RuntimeTarget launchTarget,
    required AgentId launchCli,
    required SshMemberSession? memberSshSession,
    required RemoteBusBinding? mixedRemoteBinding,
    required List<SessionHomeWarning> launchWarnings,
  }) async {
    final gateway = _host.teammateBusMcpGateway;
    // Local seats stamp the gateway /agent-status URL; start listeners even
    // when TeamBus was never installed (native / simple connect paths).
    await gateway.ensureStarted();
    if (!needsAgentStatusOnlyHttpTunnel(
      launchKind: launchTarget.kind,
      mixedRemoteBinding: mixedRemoteBinding,
    )) {
      return resolveMemberAgentStatusEndpoint(
        gateway: gateway,
        sessionId: sessionId,
        remoteBinding: mixedRemoteBinding,
      );
    }

    if (memberSshSession == null) {
      appLogger.w(
        '[agent-status] status-only SSH tunnel skipped '
        'session=$sessionId member=$memberId reason=no_ssh_session',
      );
      launchWarnings.add(
        const SessionHomeWarning.unavailable(
          diagnosticCode: 'agent_status_tunnel_unavailable',
        ),
      );
      return null;
    }

    try {
      final token = gateway.registerAgentStatusSession(sessionId: sessionId);
      final workCtx = await _host.lifecycle.resolveWorkContextForTargetId(
        launchTarget.id,
      );
      final arch = archFromUname(await memberSshSession.run('uname -m'));
      final setup =
          _host.remoteBusSetup ??
          RemoteMemberBusSetup(
            executionCapabilities: _host.executionCapabilities,
          );
      final binding = await setup.mountAndBindStatusOnly(
        tab: tab,
        memberId: memberId,
        memberSession: memberSshSession,
        gateway: gateway,
        storageFs: workCtx.fs,
        arch: arch,
        token: token,
      );
      appLogger.d(
        '[agent-status] status-only SSH tunnel ready '
        'session=$sessionId member=$memberId cli=${launchCli.value}',
      );
      return MemberAgentStatusEndpoint.remote(binding);
    } on Object catch (e, st) {
      await tab.closeMemberRemoteBusMount(memberId);
      appLogger.w(
        '[agent-status] status-only SSH tunnel failed '
        'session=$sessionId member=$memberId: $e',
        error: e,
        stackTrace: st,
      );
      launchWarnings.add(
        const SessionHomeWarning.unavailable(
          diagnosticCode: 'agent_status_tunnel_failed',
        ),
      );
      return null;
    }
  }

  void _registerAgentStatusSeat({
    required String sessionId,
    required String memberId,
    required AgentId cli,
    required bool skipPermissions,
    required MemberAgentStatusEndpoint? agentStatus,
  }) {
    final lookup = _host.agentStatusSeatLookup;
    if (lookup == null) return;

    final token = agentStatus?.token;
    _host.teammateBusMcpGateway.registerAgentStatusSession(
      sessionId: sessionId,
      token: token,
    );
    lookup.registerSeat(
      sessionId: sessionId,
      memberId: memberId,
      cli: cli,
      skipPermissions: skipPermissions,
    );
  }

  Future<SshMemberSession?> _beginRemoteMemberSshSession({
    required ChatTab tab,
    required String memberKey,
    required RuntimeTarget launchTarget,
  }) async {
    if (!usesSshTransport(launchTarget.kind)) return null;
    final factory = _host.shellFactory.transportFactory?.sshClientFactory;
    final profile = _host.shellFactory.profileFor(launchTarget);
    if (factory == null || profile == null) return null;

    await tab.closeMemberRemotePlane(memberKey);

    final session = await SshMemberSession.open(factory, profile);
    tab.attachSshSession(memberKey, session);
    return session;
  }

  /// Human-readable SSH host for provision UI. Never surfaces raw `ssh:<uuid>`.
  String _provisionHostLabel(RuntimeTarget launchTarget) {
    if (!usesSshTransport(launchTarget.kind)) return '';
    final profile = _host.shellFactory.profileFor(launchTarget);
    final name = profile?.name.trim() ?? '';
    if (name.isNotEmpty) return name;
    final host = profile?.host.trim() ?? '';
    if (host.isNotEmpty) return host;
    final label = launchTarget.label.trim();
    if (label.isNotEmpty &&
        label != launchTarget.id &&
        RuntimeTargetId.decode(label) is! SshTargetId) {
      return label;
    }
    return '';
  }
}
