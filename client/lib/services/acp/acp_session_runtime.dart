import 'package:teampilot_common/agent_id.dart';
import 'dart:async';
import 'dart:io';

import 'package:acpd/acpd.dart' as acpd;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../utils/logging/logger_utils.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'acp_client_extensions.dart';
import 'acp_connection.dart';
import 'acp_frame_logger.dart';
import 'acp_proxy_session_meta.dart';
import 'acp_session.dart';

/// l10n key surfaced when no ACP flag candidate produced a usable agent.
///
/// The runtime stays l10n-free; the UI layer resolves this key for the
/// user-facing message.
const String acpLaunchFailedVersion = 'acpLaunchFailedVersion';

/// l10n key surfaced when a separate ACP adapter binary (one whose
/// `agentExecutable` differs from the CLI executable, e.g. Claude's
/// `claude-agent-acp`) is not installed.
const String acpLaunchFailedAdapter = 'acpLaunchFailedAdapter';

/// Creates the [AcpAgentConnection] for one full agent argv + environment.
///
/// Production wires this to [AcpProcessTransport.start] plus the
/// initialize handshake; tests inject a fake returning an in-memory
/// connection (no process).
typedef AcpConnectionSpawner =
    Future<AcpAgentConnection> Function(
      List<String> argv,
      Map<String, String> env,
    );

/// Resolves the ACP launch declaration for [tool], or null when the CLI
/// declares none (then [AcpSessionRuntime.start] throws [ArgumentError]).
///
/// Injected instead of importing `services/cli/registry` from here — the
/// registry's AcpCapability already imports `services/acp`, so a reverse
/// import would be a cycle. Production passes
/// `CliToolRegistry.builtIn().capability<AcpCapability>`.
typedef AcpLaunchPlanResolver = AcpLaunchPlan? Function(AgentIdentityRef tool);

/// The per-CLI ACP launch declaration the runtime needs to spawn the agent.
///
/// Extracted from [services.cli.registry.capabilities.AcpCapability] (which
/// this layer cannot import without a cycle) by the [AcpLaunchPlanResolver].
class AcpLaunchPlan {
  const AcpLaunchPlan({
    required this.launchArgCandidates,
    required this.buildEnvironment,
    required this.agentExecutable,
    this.authenticateMethodId,
    this.forwardSessionNewMcpServers = true,
    this.supportsInPlaceSessionLoad = true,
    this.sessionNewMeta,
    this.startupTimeout = const Duration(seconds: 30),
  });

  /// Full argv candidates (executable + one ACP flag each), probe order.
  final List<List<String>> Function(String executable) launchArgCandidates;

  /// Env for the agent process (base + isolated config dir + credentials).
  final Map<String, String> Function({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv,
  })
  buildEnvironment;

  /// Binary that speaks ACP on stdio, mapped from the CLI executable.
  final String Function(String cliExecutable) agentExecutable;

  /// ACP `authenticate` method id to send after initialize, if any.
  ///
  /// Cursor sets `cursor_login`; Gemini and Claude leave this null so the
  /// handshake stays initialize-only.
  final String? authenticateMethodId;

  /// When false, [AcpSessionRuntime.start] opens `session/new` with an empty
  /// MCP list even if the caller passed servers (isolated `mcp.json` remains).
  final bool forwardSessionNewMcpServers;

  /// Whether an already-open session tolerates an in-place `session/load`
  /// (history reconciliation). Qoder retires the active session instead; its
  /// capability declares `false` and the runtime skips replays entirely.
  final bool supportsInPlaceSessionLoad;

  /// Extra `session/new` `_meta` derived from the process env (mixed Claude
  /// `disallowedTools` / `allowedTools`). Null or empty is omitted on the wire.
  final Map<String, Object?> Function(Map<String, String> env)? sessionNewMeta;

  /// Bound for the session open request (`session/new`, `session/load`,
  /// `session/resume`). Slow-starting agents raise it through their capability.
  final Duration startupTimeout;
}

/// The spawner reported that the candidate flag was rejected: the agent
/// process exited (or errored) before the ACP handshake completed — the
/// signature of an unknown/renamed flag. Only this failure moves the runtime
/// on to the next candidate; anything else is a real error and is rethrown.
class AcpFlagRejected implements Exception {
  AcpFlagRejected(this.message);

  final String message;

  @override
  String toString() => 'AcpFlagRejected: $message';
}

/// The agent rejected or aborted ACP `authenticate` (typically not logged in).
///
/// [message] is diagnostic. The UI surfaces the not-logged-in copy and the
/// runtime must not try another argv candidate.
class AcpAuthenticateException implements Exception {
  AcpAuthenticateException(this.message);

  final String message;

  @override
  String toString() => 'AcpAuthenticateException: $message';
}

/// Thrown by [AcpSessionRuntime.start] when every ACP flag candidate failed.
///
/// [reason] carries the l10n key [acpLaunchFailedVersion]; the UI layer
/// resolves it for display.
class AcpLaunchException implements Exception {
  AcpLaunchException({required this.reason});

  final String reason;

  @override
  String toString() => 'AcpLaunchException: $reason';
}

/// The runtime surface the chat layer consumes.
///
/// Extracted from [AcpSessionRuntime] so the chat cubit and its tests can
/// depend on the seam (all-stub fakes) instead of the concrete process-backed
/// runtime.
abstract interface class AcpSessionRuntimeApi {
  /// Whether [start] has produced a live session.
  bool get isStarted;

  /// The id of the open ACP session.
  String get sessionId;

  /// Spawns the agent process and opens the ACP session.
  ///
  /// [mcpServers] is forwarded to `session/new`. Personal callers omit it.
  Future<void> start({
    required AgentIdentityRef tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
  });

  /// Assigns [policy] for subsequent permission requests on the open session.
  void setPermissionPolicy(LaunchSecurityPolicy policy);

  /// Sends one prompt turn; resolves once the turn's stop event is emitted.
  Future<void> prompt(String text);

  /// Turn events for the open session.
  Stream<AcpSessionUpdate> get updates;

  /// Permission cards surfaced by the agent during the open session.
  Stream<AgentPermissionRequest> get permissionRequests;

  /// Blocking Cursor extension requests (ask / plan) for the open session.
  Stream<AcpPendingClientRequest> get clientRequests;

  /// Auth notice captured during handshake (`_auth/status_update` can
  /// arrive before the chat layer subscribes to [updates]).
  AcpAuthNotice? get lastAuthNotice;

  /// The live session's agent-process exit code, if observable.
  ///
  /// Never completes for non-process-backed spawn connections (tests /
  /// in-memory transports); callers must not await it unguarded.
  Future<int>? get agentProcessExitCode;

  /// Answers the currently held permission request (if any).
  Future<AgentPermissionReplyKind?> answerPermission(
    AgentPermissionReplyKind reply, {
    AgentPermissionAlwaysOption? always,
  });

  /// Answers the currently held ask-question request (if any).
  Future<void> answerAsk(AcpAskHoldReply reply);

  /// Answers the currently held create-plan request (if any).
  Future<void> answerPlan(AcpPlanHoldReply reply);

  /// Cancels the current prompt turn.
  void cancel();

  /// Disposes the open session (if any) and the agent connection (if any).
  Future<void> close();
}

/// Optional ACP capability: replay the agent's own session history.
///
/// Separate from [AcpSessionRuntimeApi] so existing all-stub fakes stay valid;
/// the chat layer checks the runtime against this interface before reconciling
/// out-of-turn work (ACP v1 has no live update for it).
abstract interface class AcpHistorySyncApi {
  /// Replays the open session and returns its mapped updates without emitting
  /// them on [AcpSessionRuntimeApi.updates].
  ///
  /// Returns an empty list when no session is open.
  Future<List<AcpSessionUpdate>> loadHistory();
}

/// Optional ACP capability: the local agent OS pid, when process-backed.
///
/// Separate from [AcpSessionRuntimeApi] so existing all-stub fakes stay valid;
/// the Resource Manager checks the runtime against this interface before
/// registering a metrics pid. SSH / in-memory runtimes simply do not implement
/// it, or report null.
abstract interface class AcpAgentProcessPidApi {
  /// The agent process id, or null when there is no local process to measure.
  int? get agentPid;
}

/// Optional ACP capability: model selection on an open session.
///
/// Separate from [AcpSessionRuntimeApi] so existing all-stub fakes stay valid;
/// the chat layer checks the runtime against this interface before showing a
/// model picker or calling [setModel]. Agents that do not advertise a `model`
/// config option report a null [modelState] through this interface.
abstract interface class AcpModelSwitchApi {
  /// The agent's current model selector, or null when it advertises none.
  AcpModelState? get modelState;

  /// Switches the open session to [modelId] via `session/set_config_option`.
  Future<void> setModel(String modelId);
}

/// Optional ACP capability: commands advertised by the agent.
///
/// Separate from [AcpSessionRuntimeApi] so existing all-stub fakes stay valid,
/// mirroring [AcpModelSwitchApi]. The list is the last non-empty one seen in
/// the open session, so a handshake-time advertisement survives the gap before
/// the chat layer subscribes to [AcpSessionRuntimeApi.updates].
abstract interface class AcpAvailableCommandsApi {
  List<AcpAvailableCommand> get availableCommands;
}

/// Owns one ACP agent session for the chat layer: spawn + flag probe +
/// session lifecycle.
///
/// [start] probes each flag candidate from the tool's launch plan in order —
/// a candidate whose process dies before the handshake completes (see
/// [AcpFlagRejected]) is skipped, any other failure is rethrown, and
/// exhaustion throws [AcpLaunchException]. On success the runtime holds the
/// single open session and delegates [prompt]/[updates]/
/// [permissionRequests]/[answerPermission]/[cancel] to it; [close] disposes
/// both the session and the connection.
class AcpSessionRuntime
    implements
        AcpSessionRuntimeApi,
        AcpHistorySyncApi,
        AcpAgentProcessPidApi,
        AcpModelSwitchApi,
        AcpAvailableCommandsApi {
  AcpSessionRuntime({
    required AcpConnectionSpawner spawner,
    required this.logger,
    AcpLaunchPlanResolver? launchPlanFor,
  }) : _spawner = spawner,
       _launchPlanFor = launchPlanFor ?? _unsupportedLaunchPlan;

  final AcpConnectionSpawner _spawner;
  final AcpLaunchPlanResolver _launchPlanFor;

  /// Ring-buffered protocol diagnostics for the launched agent.
  final AcpFrameLogger logger;

  AcpAgentConnection? _connection;
  AcpAgentSession? _session;

  /// The resolved launch plan, cached at [start] for per-CLI quirks such as
  /// the in-place `session/load` guard in [loadHistory]. Null before start.
  AcpLaunchPlan? _plan;

  /// Chip change while [start] is still in `session/new` (or hydrating
  /// before [start] is entered). Applied after [openSession] in preference
  /// to the [start] argument. Not cleared at the start of [start].
  LaunchSecurityPolicy? _overridePolicy;

  static AcpLaunchPlan? _unsupportedLaunchPlan(AgentIdentityRef tool) => null;

  /// `Process.start` executable-not-found (ENOENT / ERROR_FILE_NOT_FOUND)
  /// or a [PathNotFoundException].
  static bool _isMissingExecutable(Object error) {
    if (error is PathNotFoundException) return true;
    return error is ProcessException && error.errorCode == 2;
  }

  /// Whether [start] has produced a live session.
  @override
  bool get isStarted => _session != null;

  /// Spawns the agent process and opens the ACP session.
  ///
  /// Resolves the launch plan for [tool] (throws [ArgumentError] when the CLI
  /// declares no ACP capability), builds the agent environment, probes the
  /// flag candidates in order, and opens the session with
  /// `cwd = workingDirectory`. [mcpServers] is forwarded to `session/new`
  /// (empty when omitted). Throws [StateError] when a session is already
  /// open — this runtime is one-shot; [close] first.
  @override
  Future<void> start({
    required AgentIdentityRef tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
  }) async {
    if (_session != null) {
      throw StateError(
        'AcpSessionRuntime already has an open session; close it first.',
      );
    }
    final plan = _launchPlanFor(tool);
    if (plan == null) {
      throw ArgumentError.value(tool, 'tool', 'has no ACP capability');
    }
    _plan = plan;
    final env = plan.buildEnvironment(
      sessionToolDir: sessionToolDir,
      workingDirectory: workingDirectory,
      baseEnv: baseEnv,
    );

    final agent = plan.agentExecutable(executable);
    for (final argv in plan.launchArgCandidates(agent)) {
      AcpAgentConnection? connection;
      try {
        connection = await _spawner(argv, env);
        final sessionMcp = plan.forwardSessionNewMcpServers
            ? mcpServers
            : const <acpd.McpServer>[];
        if (!plan.forwardSessionNewMcpServers && mcpServers.isNotEmpty) {
          AppLogger.instance.d(
            '[acp] omit session/new mcpServers count=${mcpServers.length}',
          );
        }
        final session = await _openSession(
          connection: connection,
          resumeSessionId: resumeSessionId,
          cwd: workingDirectory,
          mcpServers: sessionMcp,
          meta: _sessionOpenMeta(
            plan: plan,
            env: env,
            connection: connection,
            cli: tool.value,
            permissionPolicy: permissionPolicy,
          ),
          timeout: plan.startupTimeout,
        );
        _connection = connection;
        _session = session;
        session.setPermissionPolicy(_overridePolicy ?? permissionPolicy);
        return;
      } on AcpFlagRejected catch (error) {
        AppLogger.instance.w(
          'ACP: flag candidate rejected ($argv): $error; trying next',
        );
        await connection?.dispose();
      } on Object catch (error) {
        // A real failure (not a flag rejection): dispose the spawned
        // connection so the process is not left running, then rethrow.
        await connection?.dispose();
        // A separate adapter binary that is not installed gets its own
        // user-actionable key; a missing CLI itself (agent == executable)
        // stays a generic launch failure. Never falls back to a PTY.
        if (agent != executable && _isMissingExecutable(error)) {
          throw AcpLaunchException(reason: acpLaunchFailedAdapter);
        }
        rethrow;
      }
    }
    throw AcpLaunchException(reason: acpLaunchFailedVersion);
  }

  /// Upper bound on `session/list` pages walked while recovering a resume cwd.
  static const int _maxSessionListPages = 20;

  /// CLI meta plus, on a proxy forward, the launch block the proxy spawns with.
  ///
  /// Direct SSH exec leaves [base] unchanged and does not send `_meta.teampilot`.
  Map<String, Object?> _sessionOpenMeta({
    required AcpLaunchPlan plan,
    required Map<String, String> env,
    required AcpAgentConnection connection,
    required String cli,
    required LaunchSecurityPolicy permissionPolicy,
  }) {
    final base = plan.sessionNewMeta?.call(env) ?? const <String, Object?>{};
    final carry = connection.acpProxyLaunch;
    if (carry == null) return base;
    return mergeAcpProxySessionMeta(
      base: base,
      cli: cli,
      argv: carry.argv,
      env: carry.env,
      permissionPolicy: permissionPolicy,
      authenticateMethodId: carry.authenticateMethodId,
    );
  }

  /// Opens the session, resuming [resumeSessionId] when the agent negotiated
  /// support.
  ///
  /// A load/resume failure is surfaced to the caller. It must never be
  /// swallowed into a fresh `session/new`: that silently replaces the user's
  /// conversation (the agent loses all context) while the UI keeps showing the
  /// old transcript. Only an agent that negotiates neither load nor resume
  /// opens a new session, because it has no way to restore one.
  Future<AcpAgentSession> _openSession({
    required AcpAgentConnection connection,
    required String? resumeSessionId,
    required String cwd,
    required List<acpd.McpServer> mcpServers,
    required Map<String, Object?> meta,
    required Duration timeout,
  }) async {
    final resumeId = resumeSessionId?.trim() ?? '';
    if (resumeId.isEmpty) {
      return connection.openSession(
        cwd: cwd,
        mcpServers: mcpServers,
        meta: meta,
        timeout: timeout,
      );
    }
    final caps = connection.negotiatedCapabilities;
    final supportsLoad = caps?.loadSession ?? false;
    final supportsResume = caps?.sessionResume ?? false;
    if (!supportsLoad && !supportsResume) {
      AppLogger.instance.w(
        'ACP: agent does not negotiate load/resume; opening a new session '
        'instead of $resumeId',
      );
      return connection.openSession(
        cwd: cwd,
        mcpServers: mcpServers,
        meta: meta,
        timeout: timeout,
      );
    }
    // The launch cwd is not authoritative: the session can move after it was
    // created (OpenCode's worktree tool relocates it), and both `session/load`
    // and `session/resume` reject a directory that does not match the
    // session's recorded one. Ask the agent for the session's current cwd
    // before resuming; fall back to the launch cwd when it cannot list.
    final resumeCwd = (caps?.sessionList ?? false)
        ? await _discoverSessionCwd(connection, resumeId) ?? cwd
        : cwd;
    if (resumeCwd != cwd) {
      AppLogger.instance.d(
        'ACP: resume $resumeId in $resumeCwd (launch cwd was $cwd)',
      );
    }
    if (supportsLoad) {
      return connection.loadSession(
        sessionId: resumeId,
        cwd: resumeCwd,
        mcpServers: mcpServers,
        meta: meta,
        timeout: timeout,
      );
    }
    return connection.resumeSession(
      sessionId: resumeId,
      cwd: resumeCwd,
      mcpServers: mcpServers,
      meta: meta,
      timeout: timeout,
    );
  }

  /// Walks `session/list` until [sessionId] is found and returns its cwd.
  ///
  /// Returns null when the agent cannot list, the id is absent, or the call
  /// fails; the caller then resumes with the known cwd and surfaces any agent
  /// error instead of silently starting a new session.
  Future<String?> _discoverSessionCwd(
    AcpAgentConnection connection,
    String sessionId,
  ) async {
    try {
      String? cursor;
      for (var page = 0; page < _maxSessionListPages; page++) {
        final response = await connection.listSessions(cursor: cursor);
        for (final session in response.sessions) {
          if (session.sessionId != sessionId) continue;
          final sessionCwd = session.cwd.trim();
          return sessionCwd.isEmpty ? null : sessionCwd;
        }
        cursor = response.nextCursor;
        if (cursor == null || cursor.isEmpty) return null;
      }
    } on Object catch (error) {
      AppLogger.instance.w(
        'ACP: session/list failed while resolving $sessionId: $error',
      );
    }
    return null;
  }

  /// The id of the open ACP session (throws [StateError] before [start]).
  @override
  String get sessionId => _session!.sessionId;

  /// Sends one prompt turn; resolves once the turn's stop event is emitted.
  @override
  Future<void> prompt(String text) => _session!.prompt(text);

  /// Replays the open session's history without emitting it on [updates].
  ///
  /// Skipped entirely when the CLI's launch plan declares
  /// [AcpLaunchPlan.supportsInPlaceSessionLoad] `false`: such an agent
  /// (qoder) retires the active session on a duplicate `session/load`,
  /// killing every later prompt with "Session not found".
  @override
  Future<List<AcpSessionUpdate>> loadHistory() async {
    final session = _session;
    if (session == null) return const [];
    if (!(_plan?.supportsInPlaceSessionLoad ?? true)) {
      AppLogger.instance.d(
        '[acp] skip in-place history replay: CLI does not support '
        'session/load on an open session',
      );
      return const [];
    }
    return session.loadHistory();
  }

  /// Turn events for the open session.
  @override
  Stream<AcpSessionUpdate> get updates {
    final session = _session;
    if (session == null) {
      throw StateError('AcpSessionRuntime has no open session yet.');
    }
    return session.updates;
  }

  /// Permission cards surfaced by the agent during the open session.
  @override
  Stream<AgentPermissionRequest> get permissionRequests {
    final session = _session;
    if (session == null) {
      throw StateError('AcpSessionRuntime has no open session yet.');
    }
    return session.permissionRequests;
  }

  /// Blocking Cursor extension requests (ask / plan) for the open session.
  @override
  Stream<AcpPendingClientRequest> get clientRequests {
    final session = _session;
    if (session == null) {
      throw StateError('AcpSessionRuntime has no open session yet.');
    }
    return session.clientRequests;
  }

  @override
  AcpAuthNotice? get lastAuthNotice => _connection?.lastAuthNotice;

  /// The live session's agent-process exit code, if observable.
  @override
  Future<int>? get agentProcessExitCode =>
      _session?.connection.agentProcessExitCode;

  /// The local agent OS pid, or null before a process-backed start / after
  /// close.
  @override
  int? get agentPid => _connection?.agentPid;

  /// Answers the currently held permission request (if any).
  @override
  Future<AgentPermissionReplyKind?> answerPermission(
    AgentPermissionReplyKind reply, {
    AgentPermissionAlwaysOption? always,
  }) => _session!.answerPermission(reply, always: always);

  @override
  Future<void> answerAsk(AcpAskHoldReply reply) => _session!.answerAsk(reply);

  @override
  Future<void> answerPlan(AcpPlanHoldReply reply) =>
      _session!.answerPlan(reply);

  /// Assigns [policy] for subsequent permission requests.
  ///
  /// Stashes the value so a chip change during [start]'s `session/new`
  /// still wins over the [start] argument after [openSession] returns.
  @override
  void setPermissionPolicy(LaunchSecurityPolicy policy) {
    _overridePolicy = policy;
    _session?.setPermissionPolicy(policy);
  }

  /// The open agent's model selector, or null when it advertises none.
  @override
  AcpModelState? get modelState => _session?.modelState;

  /// The open agent's last advertised command list; empty when none yet.
  @override
  List<AcpAvailableCommand> get availableCommands =>
      _session?.availableCommands ?? const [];

  /// Switches the open agent session's model via `session/set_config_option`.
  @override
  Future<void> setModel(String modelId) async {
    final session = _session;
    if (session == null) {
      throw StateError('Cannot switch model before the ACP session is open.');
    }
    await session.setModel(modelId);
  }

  /// Cancels the current prompt turn.
  ///
  /// No-op when called before [start] opens a session.
  @override
  void cancel() => _session?.cancel();

  /// Disposes the open session (if any) and the agent connection (if any).
  ///
  /// Safe to call before [start] and idempotent afterwards.
  @override
  Future<void> close() async {
    _plan = null;
    _session?.dispose();
    _session = null;
    final connection = _connection;
    _connection = null;
    await connection?.dispose();
  }
}
