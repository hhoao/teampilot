import 'package:acpd/acpd.dart' as acpd;

import 'package:teampilot_common/teampilot_common.dart';
import 'acp_client_extensions.dart';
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

/// Thrown by [AcpSessionRuntimeApi.start] when a CLI whose ACP mode needs a
/// separate adapter binary could not spawn that binary locally (ENOENT).
///
/// The chat layer maps this to the "install the ACP adapter" copy instead of
/// the generic launch-failure message.
final class AcpAdapterMissingException implements Exception {
  const AcpAdapterMissingException([this.executable = '']);

  /// The adapter executable that could not be spawned, when known.
  final String executable;

  @override
  String toString() => executable.isEmpty
      ? 'ACP adapter binary is missing'
      : 'ACP adapter binary is missing: $executable';
}

/// The runtime surface the chat layer consumes.
///
/// The package-backed runtime and test fakes implement this seam, so the chat
/// cubit never depends on a concrete transport.
abstract interface class AcpSessionRuntimeApi {
  /// Whether [start] has produced a live session.
  bool get isStarted;

  /// The id of the open ACP session.
  String get sessionId;

  /// Spawns the agent process and opens the ACP session.
  ///
  /// [mcpServers] is forwarded to `session/new`. Personal callers omit it.
  Future<void> start({
    required AgentId tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
    List<String> additionalDirectories = const [],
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

/// Optional ACP capability: switch the open seat to a different native session
/// on the same live agent process.
///
/// Separate from [AcpSessionRuntimeApi] so existing all-stub fakes stay valid;
/// the chat layer checks the runtime against this interface before taking the
/// process-reuse rewind path (a full relaunch pays for a fresh `initialize`).
abstract interface class AcpSessionReloadApi {
  /// Whether this agent can load a different session on its live process.
  ///
  /// Cheap and side-effect free: the rewind path checks it *before* restoring
  /// the work tree, because restoring under an agent that will then be stopped
  /// lets its shutdown flush clobber the restore.
  bool get supportsSessionReload;

  /// Loads [nativeSessionId] on the live connection and returns its replayed
  /// updates without emitting them on [AcpSessionRuntimeApi.updates].
  ///
  /// Throws when no session is open, a turn is in flight, or the agent cannot
  /// switch sessions in place.
  Future<List<AcpSessionUpdate>> reloadSession(String nativeSessionId);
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

/// Optional ACP capability: operating-mode selection on an open session.
///
/// Separate from [AcpSessionRuntimeApi] so existing all-stub fakes stay valid,
/// mirroring [AcpModelSwitchApi]. Agents without `modes` report a null
/// [modeState] through this interface, and the compose chip stays hidden.
abstract interface class AcpModeSwitchApi {
  /// The agent's current mode list, or null when it advertises none.
  AcpModeState? get modeState;

  /// Switches the open session to [modeId] via `session/set_mode`.
  Future<void> setMode(String modeId);
}

/// Optional ACP capability: the agent's non-model config options.
///
/// Thought level, speed, and boolean toggles travel as `configOptions` next to
/// the model selector. Separate from [AcpSessionRuntimeApi] so existing
/// all-stub fakes stay valid; the compose chip row checks the runtime against
/// this interface before rendering anything. Agents that advertise none report
/// an empty list.
abstract interface class AcpConfigOptionApi {
  /// Advertised options excluding the model selector, in the agent's order.
  List<AcpConfigOption> get configOptions;

  /// Sets a select option to [value] via `session/set_config_option`.
  Future<void> setConfigOption(String configId, String value);

  /// Sets a boolean option to [value] via `session/set_config_option`.
  Future<void> setBooleanConfigOption(String configId, bool value);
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
