import 'dart:async';
import 'dart:convert';

import 'package:acpd/acpd.dart' as acpd;
import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show SeatBinding, ToolDiffSnapshot;
import '../../../models/acp_session_selection.dart';
import '../../../services/acp/acp_agent_session_store.dart';
import 'package:teampilot_common/teampilot_common.dart';
import '../../../services/acp/acp_chat_extension_fold.dart';
import '../../../services/acp/acp_chat_strings.dart';
import '../../../services/acp/acp_chat_transcript.dart';
import '../../../services/acp/acp_chat_transcript_replay.dart';
import '../../../services/session_sync/session_content_invalidation_bus.dart';
import '../../../services/session_sync/session_content_stream_bus.dart';
import '../../../services/acp/acp_client_extensions.dart';
import '../../../services/acp/acp_edit_hunk.dart';
import '../../../services/acp/acp_model_ref.dart';
import '../../../services/acp/acp_rpc_error.dart';
import '../../../services/acp/acp_session.dart';
import '../../../services/acp/acp_tool_bubble.dart';
import '../../../services/acp/acp_session_runtime.dart';
import '../../../services/acp/package_acp_session_runtime.dart';
import '../../../services/acp/acp_stream_channel_parts.dart';
import '../../../utils/logging/logger.dart';

/// Lifecycle phase of the terminal-less ACP chat session.
enum AcpChatPhase {
  /// Agent process spawn + handshake in flight.
  launching,

  /// Handshake done; waiting for the first prompt.
  ready,

  /// Turn finished; ready for the next prompt.
  idle,

  /// Session is over (launch failure or process crash); no further prompts.
  ended,
}

/// What the agent is doing inside the current turn.
///
/// [none] means no turn is in flight. When several signals are live at once
/// the precedence is [toolRunning] > [generating] > [thinking].
enum AcpChatActivity { none, thinking, generating, toolRunning }

/// Why the session ended / errored.
enum AcpChatErrorKind {
  /// Every ACP flag candidate failed (old CLI version).
  launchFailedVersion,

  /// The agent answered `initialize` with an ACP version this client cannot
  /// speak (e.g. a v2 agent). Distinct from [launchFailedVersion]: the CLI is
  /// current, the *agent* is newer than TeamPilot.
  unsupportedProtocolVersion,

  /// The separate ACP adapter binary is not installed.
  launchFailedAdapter,

  /// The agent process could not be spawned or never completed the handshake
  /// (binary missing, spawn/install failure, handshake error). Distinct from
  /// [processExited], which is a mid-session crash of an already-open session.
  launchFailed,

  /// The agent process exited before the session was closed.
  processExited,

  /// The agent reported ACP `auth_required` (-32000) and no fresh lease
  /// could be minted; the user must sign in under Settings → Providers.
  authRequired,
}

/// Terminal error surfaced with [AcpChatPhase.ended].
class AcpChatError {
  const AcpChatError({required this.kind, required this.message});

  final AcpChatErrorKind kind;

  /// Already-localized user-facing copy.
  final String message;
}

/// Result of the single `auth_required` recovery attempt.
///
/// [recovered] means the retry opened a live session and the launcher must
/// finish the normal start wiring. The two failure kinds select the end state:
/// the user must sign in ([needsLogin]) or the retry died during launch for a
/// non-credential reason ([launchFailure]) and the generic launch copy applies.
enum _AuthRecoveryOutcome { recovered, needsLogin, launchFailure }

/// State of [AcpChatRuntimeCubit].
class AcpChatRuntimeState {
  const AcpChatRuntimeState({
    this.phase = AcpChatPhase.launching,
    this.messages = const [],
    this.inTurn = false,
    this.pendingClient,
    this.error,
    this.activity = AcpChatActivity.none,
    this.historyHydrated = false,
    this.modelState,
    this.modeState,
    this.configOptions = const [],
    this.availableCommands = const [],
  });

  final AcpChatPhase phase;

  /// Chat transcript in arrival order (app-side single source).
  final List<AiMessage> messages;

  /// True from prompt submit until the turn's stop event.
  final bool inTurn;

  /// The currently held permission / ask / plan card, if any.
  final AcpPendingClientRequest? pendingClient;

  /// Permission payload when [pendingClient] is [AcpPendingPermission].
  AgentPermissionRequest? get pendingPermission {
    final pending = pendingClient;
    return pending is AcpPendingPermission ? pending.request : null;
  }

  final AcpChatError? error;

  /// What the agent is doing inside the current turn.
  final AcpChatActivity activity;

  /// True after the hydrate attempt finishes, including a thrown read.
  /// The loading pane may clear; this is not permission to rewrite the file.
  final bool historyHydrated;

  /// The agent's model selector, when it advertises one.
  final AcpModelState? modelState;

  /// The agent's operating modes, when it advertises them.
  final AcpModeState? modeState;

  /// The agent's non-model config options (thought level, speed, toggles).
  final List<AcpConfigOption> configOptions;

  /// Commands the agent advertised for this session (empty = fall back to the
  /// CLI's static table).
  final List<NativeCommand> availableCommands;

  AcpChatRuntimeState copyWith({
    AcpChatPhase? phase,
    List<AiMessage>? messages,
    bool? inTurn,
    Object? pendingClient = _unset,
    AcpChatError? error,
    bool clearError = false,
    AcpChatActivity? activity,
    bool? historyHydrated,
    Object? modelState = _unset,
    Object? modeState = _unset,
    List<AcpConfigOption>? configOptions,
    List<NativeCommand>? availableCommands,
  }) => AcpChatRuntimeState(
    phase: phase ?? this.phase,
    messages: messages ?? this.messages,
    inTurn: inTurn ?? this.inTurn,
    pendingClient: identical(pendingClient, _unset)
        ? this.pendingClient
        : pendingClient as AcpPendingClientRequest?,
    error: clearError ? null : (error ?? this.error),
    activity: activity ?? this.activity,
    historyHydrated: historyHydrated ?? this.historyHydrated,
    modelState: identical(modelState, _unset)
        ? this.modelState
        : modelState as AcpModelState?,
    modeState: identical(modeState, _unset)
        ? this.modeState
        : modeState as AcpModeState?,
    configOptions: configOptions ?? this.configOptions,
    availableCommands: availableCommands ?? this.availableCommands,
  );

  static const _unset = Object();
}

/// Snapshots the local seat after a real turn's transcript flush.
///
/// The agent session id rides along because it is what lets a later rewind
/// load this turn's session on the live process instead of relaunching.
typedef AcpTurnCheckpoint =
    Future<void> Function(
      String messageId,
      String userMessageId,
      String? nativeSessionId,
    );

/// Drives one terminal-less ACP chat session inside the workbench.
///
/// Maps [AcpSessionUpdate]s onto the shared [AiMessage] model (chunks → text
/// parts, thoughts → reasoning parts, tool calls → tool-card parts, stops →
/// idle), persists folded messages as an atomic snapshot on commit (not per
/// chunk), surfaces permission requests onto the existing attention/card
/// plumbing, and keeps turns strictly sequential (the overlap guard in
/// [AcpAgentSession.prompt] throws otherwise).
///
/// Subscribes to [AcpSessionRuntimeApi.updates] BEFORE the first prompt — the
/// broadcast stream has no buffering, so a late subscriber would lose chunks.
class AcpChatRuntimeCubit extends Cubit<AcpChatRuntimeState> {
  AcpChatRuntimeCubit({
    required AcpSessionRuntimeApi runtime,
    required this.sessionId,
    required this.tool,
    this.seatMemberId = acpMemberId,
    this.launchProvider = '',
    this.launchModel = '',
    this.sessionMode = '',
    this.sessionConfig = const {},
    this.preferenceDefaults = const {},
    this.onSelectionChanged,
    this.onUserActivity,
    AgentAttentionPort? attention,
    AcpChatTranscriptWriter? transcript,
    AcpAgentSessionStore? agentSession,
    SeatBackgroundLeasePort? seatLeases,
    AcpBackgroundTranscriptSourceFactory? backgroundTranscriptFactory,
    AcpBackgroundLivenessProbeFactory? backgroundLivenessFactory,
    this.backgroundSyncWindow = defaultBackgroundSyncWindow,
    this.holdsLeaseForOutOfTurnRun = false,
    this.toolBubbles,
    this.chunkCoalesceWindow = defaultChunkCoalesceWindow,
    this.computeEditHunks = acpEditHunksOffIsolate,
    this.onTurnCheckpoint,
    this.authRecovery,
    this.localDirectoryExists,
  }) : _runtime = runtime,
       _attention = attention,
       _transcript = transcript,
       _agentSession = agentSession,
       _seatLeases = seatLeases,
       _backgroundTranscriptFactory = backgroundTranscriptFactory,
       _backgroundLivenessFactory = backgroundLivenessFactory,
       super(const AcpChatRuntimeState()) {
    _selection = AcpSessionSelection(
      mode: sessionMode.trim(),
      config: sessionConfig,
    );
  }

  /// Synthetic seat member id — an ACP session has exactly one member, the
  /// agent (mirrors [AcpAgentSession]'s permission hold seat).
  static const acpMemberId = 'acp';

  /// Aggregate background-task lease id (ACP has no per-task completion
  /// signal, so the whole watch shares one coarse hold).
  static const backgroundLeaseId = 'acp-background-task';

  /// Upper bound on how long a background watch holds the seat lease.
  ///
  /// The watch itself is event-driven: out-of-turn `session/update` frames and
  /// the agent's `session_end` end it. This window only bounds a watch whose
  /// agent never reports anything, so the lease cannot be held forever.
  static const defaultBackgroundSyncWindow = Duration(minutes: 45);

  static const _uuid = Uuid();

  final AcpSessionRuntimeApi _runtime;

  /// Runtime-issued binding for this seat, or null for test fakes / before
  /// the package runtime opened the seat.
  SeatBinding? get seatBinding => switch (_runtime) {
    final PackageAcpSessionRuntime runtime => runtime.binding,
    _ => null,
  };
  final String sessionId;
  final AgentId tool;
  final String seatMemberId;

  /// Maps ACP tool identity onto this agent's shell, file, and edit cards.
  ///
  /// Null keeps the previous behavior: the human title is stored as the tool
  /// name. Production attach always supplies the agent's history resolvers.
  final AcpToolBubbleAdapter? toolBubbles;

  /// Launch identity persisted on the session (provider row + model ref).
  ///
  /// Applied to the agent once after [start]: OpenCode v2 ignores
  /// `opencode.json`'s `model` for ACP sessions, so without this a restart
  /// silently falls back to the agent's default model.
  final String launchProvider;
  final String launchModel;

  /// Durable ACP selection restored on every attach.
  ///
  /// Seeded from the session row (or the member binding). After the agent
  /// opens, [start] aligns it to this value; a mode/config the agent no longer
  /// advertises is dropped instead of blocking the launch. A change made in
  /// the session is written back through [onSelectionChanged].
  final String sessionMode;

  /// Whether [sessionMode] was already offered to the agent (once per cubit).
  var _sessionModeApplied = false;

  /// Durable config options, by option id.
  ///
  /// Values are the wire value for a select and `'true'`/`'false'` for a
  /// boolean. Applied once after [start], dropping ids the agent does not
  /// advertise.
  final Map<String, String> sessionConfig;

  /// Whether [sessionConfig] was already offered to the agent (once per cubit).
  var _sessionConfigApplied = false;

  /// Package product defaults keyed by ACP's reserved category.
  ///
  /// Used only for a category the session has no stored value for, and only
  /// when the agent still advertises the value.
  final Map<String, String> preferenceDefaults;

  /// Reports the merged selection after the operator changes a control.
  final Future<void> Function(AcpSessionSelection selection)?
  onSelectionChanged;

  /// Last selection this cubit considers durable.
  late AcpSessionSelection _selection;

  /// True while [start] is reconciling the agent to the stored selection.
  ///
  /// The per-option setters would otherwise persist a half-applied snapshot;
  /// the apply loop persists once when it finishes.
  var _applyingSelection = false;

  /// Persists the live mode/config snapshot, when it differs from [_selection].
  ///
  /// Reads the runtime instead of the requested value so the row records what
  /// the agent actually accepted (a rejected set is never written).
  void _persistSelection() {
    if (_applyingSelection) return;
    final options = _readConfigOptions();
    final config = <String, String>{};
    for (final option in options) {
      if (option.category == AcpConfigCategory.model) continue;
      if (option.isBoolean) {
        final value = option.currentBoolean;
        if (value != null) config[option.id] = value ? 'true' : 'false';
        continue;
      }
      final value = option.currentValue;
      if (value != null) config[option.id] = value;
    }
    final next = AcpSessionSelection(
      mode: _readModeState()?.currentId ?? _selection.mode,
      config: config,
    );
    if (next == _selection) return;
    _selection = next;
    final sink = onSelectionChanged;
    if (sink == null) return;
    unawaited(
      sink(next).catchError((Object error, StackTrace stackTrace) {
        appLogger.w(
          '[acp-chat] session $sessionId persist ACP selection failed: $error',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
  }

  /// Bumps the session's `updatedAt` when the operator submits a prompt, so
  /// the conversation list's relative time and `recentlyUpdated` order move
  /// like the PTY path (which touches on every user line). Null in tests.
  final void Function(String sessionId)? onUserActivity;

  /// Re-mints the launch credentials on ACP `auth_required`. Returns true when
  /// a fresh lease is available and the launch may be retried once. Null when
  /// the CLI has no credential capability (the failure is then terminal).
  final Future<bool> Function(String sessionId)? authRecovery;

  /// Local launch preflight: resolves whether the effective working directory
  /// exists. Null for remote (SSH / Termux) launches and tests without a real
  /// filesystem — the check is then skipped.
  ///
  /// Catches the case where a session's recorded folder was moved/deleted:
  /// `Process.start` would otherwise fail with the same ENOENT as a missing
  /// executable and surface the generic launch copy.
  final Future<bool> Function(String path)? localDirectoryExists;

  /// Snapshots the local seat after a real turn's transcript flush. Null when
  /// the runtime is remote, git is missing, or tests do not inject a hook.
  AcpTurnCheckpoint? onTurnCheckpoint;

  final AgentAttentionPort? _attention;
  final AcpChatTranscriptWriter? _transcript;
  final AcpAgentSessionStore? _agentSession;
  final SeatBackgroundLeasePort? _seatLeases;
  final AcpBackgroundTranscriptSourceFactory? _backgroundTranscriptFactory;
  final AcpBackgroundLivenessProbeFactory? _backgroundLivenessFactory;

  /// Reads the agent's own metadata for out-of-turn work, built once the agent
  /// session id is known. Null when this CLI keeps no readable evidence.
  AcpBackgroundLivenessProbe? _backgroundLiveness;

  /// Incremental reader of the agent's own transcript, built once the agent
  /// session id is known. Null when this CLI keeps no readable transcript.
  AcpBackgroundTranscriptSource? _backgroundTranscript;

  /// Upper bound on how long a background watch holds the seat lease. The
  /// watch is event-driven; this only releases a lease whose agent never
  /// reported anything.
  final Duration backgroundSyncWindow;

  /// Whether this agent reports the end of a run it started on its own (see
  /// `AcpAgentTranslator.reportsOutOfTurnRunEnd`).
  ///
  /// Only then can the watch tell "the agent resumed to handle the finished
  /// background task" from "the agent is idle again": it holds the seat lease
  /// through that resumed run and drops it on the reported end. Without the
  /// report, resumed output still means the watch is over.
  final bool holdsLeaseForOutOfTurnRun;

  /// Upper bound on how long streamed text/reasoning deltas stay buffered
  /// before one state emit carries them all.
  ///
  /// ACP adapters emit one `agent_message_chunk` per token, and every chunk
  /// used to rebuild the whole transcript (identity merge, thread rebuild,
  /// markdown compile of the entire growing message). Batching to roughly one
  /// emit per frame window keeps those costs proportional to the window, not
  /// to the token rate. [Duration.zero] disables batching for callers that
  /// drive updates synchronously (tests).
  final Duration chunkCoalesceWindow;

  /// Production default: ~16 live tip updates per second.
  static const defaultChunkCoalesceWindow = Duration(milliseconds: 60);

  /// Computes edit-card hunks off the UI isolate for large diffs.
  ///
  /// Injected so tests can run it inline and control when it completes;
  /// production uses [acpEditHunksOffIsolate].
  final Future<List<AiEditHunk>> Function(List<ToolDiffSnapshot> diffs)
  computeEditHunks;

  AcpChatStrings? _strings;
  StreamSubscription<AcpSessionUpdate>? _updatesSub;
  StreamSubscription<AgentPermissionRequest>? _permissionSub;
  StreamSubscription<AcpPendingClientRequest>? _clientRequestsSub;
  ({String text, int serial, String? clientTurnId})? _queuedPrompt;
  int _turnSerial = 0;
  bool _closing = false;
  Future<void>? _hydrateInFlight;

  /// How long [cancelTurn] waits for the runtime's cancelled stop before it
  /// ends the turn locally. Only non-acknowledging agents hit this; the
  /// runtime normally resolves the prompt synchronously on cancel.
  static const cancelSettleGrace = Duration(seconds: 2);

  Timer? _cancelSettleTimer;

  /// Drop live turn updates from a cancelled turn until the next prompt owns
  /// the stream. Agents that ignore `session/cancel` (CodeBuddy aborts its
  /// model stream and auto-retries) keep emitting chunks for the abandoned
  /// turn; those must not reach the transcript.
  bool _ignoreLiveTurnUpdates = false;

  /// True only when [AcpChatTranscriptWriter.loadMessages] returned (missing
  /// file, empty, garbage→[], or a decoded list). Stays false for this cubit's
  /// lifetime if the initial load threw, so a later persist cannot replace an
  /// unread file after a transient I/O error. The user still chats in memory;
  /// disk stays the unread file until the next successful reopen.
  bool _allowPersist = false;

  /// Tool-call ids opened this turn and not yet terminated.
  final Set<String> _runningToolCalls = {};

  /// Snapshot of the message list being rebuilt by a history reconciliation.
  /// Non-null while replay updates are folded; prevents them from touching the
  /// live turn trackers or emitting intermediate states.
  List<AiMessage>? _replayMessages;

  /// In-flight [syncHistory] so overlapping background reconciles coalesce.
  Future<void>? _historySyncInFlight;

  /// Set after a version switch: the restored branch snapshot is authoritative
  /// and the agent's session is append-only, so a history replay would inject
  /// turns from other branches. Cleared by the next real prompt.
  var _restoredBranchTranscript = false;

  /// Launch inputs [reloadSession] needs to rebind the seat after an in-place
  /// session switch: the tool dir the background probes are scoped to, and the
  /// cwd persisted with the agent session record.
  String _sessionToolDir = '';
  String _sessionWorkingDirectory = '';

  /// The launch-time reconcile was skipped because the first prompt arrived
  /// before the handshake finished. Run it once that turn ends (or the queued
  /// prompt is cancelled) instead of blocking the turn behind `session/load`.
  bool _reconcileAfterTurn = false;

  /// Out-of-turn watch: armed by a background tool call, disarmed when the
  /// session closes, the completion is observed, or [backgroundSyncWindow]
  /// elapses. Holds the single expiry timer; nothing is requested while live.
  Timer? _backgroundSyncTimer;
  DateTime? _backgroundSyncStartedAt;

  /// A background tool call was opened during the live turn in progress.
  /// [endTurn] arms the watch when this is set.
  bool _turnHadBackgroundToolCall = false;

  /// Cursor child agents still running after the parent tool returned.
  /// Keyed by `subagentSessionId`. Empty values mean "alive, no label yet".
  final Map<String, String> _liveSubagents = {};

  /// In-memory child session ↔ parent tool call indexes for out-of-order frames.
  final Map<String, String> _subagentToolCallBySession = {};
  final Map<String, String> _subagentSessionByToolCall = {};

  /// Signature of the diffs already turned into an edit hunk, per tool call.
  ///
  /// A tool call re-sends the same diffs on every status patch, and re-running
  /// the whole-file diff for each would jank the UI. The signature is cheap
  /// (lengths plus cached string hashes), so identical frames reuse the hunk
  /// the part already carries.
  final Map<String, String> _editHunkDiffSignature = {};

  /// Diffs currently being diffed on a worker isolate, per tool call.
  ///
  /// Holds the signature handed off, so a repeated status patch does not spawn
  /// a second isolate for the same text, and a stale result is dropped when a
  /// newer diff supersedes it.
  final Map<String, String> _pendingEditHunkSignature = {};

  /// Every Cursor child spawned this watch has already reported a terminal
  /// state. Stops [endTurn] from arming a lease for work that already finished.
  bool _cursorSubagentsSettled = false;

  /// Human-readable description of the background tool call opened this turn,
  /// surfaced on the seat lease so the sidebar can say what is still running.
  String? _turnBackgroundLabel;

  /// A background watch is live (lease held, expiry scheduled).
  bool _backgroundWorkActive = false;

  /// The watch has seen the agent resume on its own (live output, or replayed
  /// output past the arm-time baseline). That is a follow-up run in flight —
  /// distinct from the background task having finished.
  bool _resumedRunActive = false;

  /// Whether the watch has not folded a reconcile yet (used to tell a fast
  /// completion of the armed task from a brand-new background launch).
  bool _backgroundFirstReplay = true;

  /// Total assistant text length observed at watch arm. Growth past this with
  /// no new background tool call means the agent resumed (task finished).
  int? _backgroundBaselineTextLen;

  /// Background tool-call ids already folded this watch. A replay carrying a
  /// new id means another background task started, so the watch continues.
  final Set<String> _backgroundKnownBgIds = {};

  /// Background tool-call ids seen while folding the replay in flight. Reset
  /// per reconcile; used to detect a newly launched task.
  final Set<String> _replayedBackgroundToolCalls = {};

  /// Whether the current turn has emitted any message chunk yet.
  bool _seenChunkThisTurn = false;

  /// Streamed text/reasoning runs buffered until [chunkCoalesceWindow] closes.
  ///
  /// A contiguous run appends into one [StringBuffer], so a burst of token
  /// chunks costs O(delta) instead of re-concatenating the whole message for
  /// every chunk. Runs are kept separate across text/thought switches so the
  /// message part order is identical to the unbatched path.
  final List<_PendingStreamRun> _pendingStreamRuns = [];
  Timer? _chunkFlushTimer;
  Timer? _contentInvalidationTimer;
  Timer? _streamPublishTimer;
  List<AiMessage> _lastStreamedMessages = const [];
  List<AiMessage>? _pendingStreamSnapshot;
  DateTime? _lastStreamPublishAt;

  /// Activity implied by the turn trackers. Callers must have already updated
  /// the trackers for the event in hand.
  AcpChatActivity _turnActivity() {
    if (_runningToolCalls.isNotEmpty) return AcpChatActivity.toolRunning;
    if (_seenChunkThisTurn) return AcpChatActivity.generating;
    return AcpChatActivity.thinking;
  }

  /// Clears the per-turn trackers. Called when a turn opens and when it ends.
  void _resetTurnTrackers() {
    _seenChunkThisTurn = false;
    _runningToolCalls.clear();
    _editHunkDiffSignature.clear();
    _turnHadBackgroundToolCall = false;
    _turnBackgroundLabel = null;
  }

  /// Injects localized copy; must run before [start].
  void ensureStrings(AcpChatStrings strings) => _strings ??= strings;

  /// The local agent OS pid, or null when the runtime has no process to
  /// measure (SSH / tests). Consumed by the Resource Manager metrics registry.
  int? get agentPid {
    final runtime = _runtime;
    if (runtime is! AcpAgentProcessPidApi) return null;
    return (runtime as AcpAgentProcessPidApi).agentPid;
  }

  /// Reads the runtime's model selector through the optional ACP capability.
  AcpModelState? _readModelState() {
    final runtime = _runtime;
    if (runtime is! AcpModelSwitchApi) return null;
    return (runtime as AcpModelSwitchApi).modelState;
  }

  /// Reads the runtime's mode list through the optional ACP capability.
  AcpModeState? _readModeState() {
    final runtime = _runtime;
    if (runtime is! AcpModeSwitchApi) return null;
    return (runtime as AcpModeSwitchApi).modeState;
  }

  /// Reads the runtime's non-model config options through the optional ACP
  /// capability (empty when the runtime advertises none).
  List<AcpConfigOption> _readConfigOptions() {
    final runtime = _runtime;
    if (runtime is! AcpConfigOptionApi) return const [];
    return (runtime as AcpConfigOptionApi).configOptions;
  }

  /// Reads commands the agent advertised during the handshake, through the
  /// optional ACP capability (the update stream is not subscribed yet).
  ///
  /// The cast is explicit because the two capabilities are unrelated
  /// interfaces, so the `is!` check cannot promote the local.
  List<NativeCommand> _readAvailableCommands() {
    final runtime = _runtime;
    if (runtime is! AcpAvailableCommandsApi) return const [];
    return _toNativeCommands(
      (runtime as AcpAvailableCommandsApi).availableCommands,
    );
  }

  static List<NativeCommand> _toNativeCommands(
    List<AcpAvailableCommand> commands,
  ) => [
    for (final command in commands)
      NativeCommand(
        name: command.name,
        descriptionText: command.description.isEmpty
            ? null
            : command.description,
        argumentHint: command.inputHint,
      ),
  ];

  /// Whether this runtime can switch models without restarting the agent.
  bool get supportsModelSwitch => _runtime is AcpModelSwitchApi;

  /// Switches the open session's model via the agent's `model` config option.
  ///
  /// Returns false when the runtime does not support model switching, the
  /// session has ended, or the agent rejects the request. A successful call
  /// updates [AcpChatRuntimeState.modelState] from the agent's response.
  Future<bool> setModel(String modelId) async {
    final modelRuntime = _runtime is AcpModelSwitchApi
        ? _runtime as AcpModelSwitchApi
        : null;
    if (modelRuntime == null) return false;
    if (_closing || isClosed || state.phase == AcpChatPhase.ended) return false;
    try {
      await modelRuntime.setModel(modelId);
      if (!isClosed) emit(state.copyWith(modelState: modelRuntime.modelState));
      return true;
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId model switch failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  /// Whether this runtime can switch modes without restarting the agent.
  bool get supportsModeSwitch => _runtime is AcpModeSwitchApi;

  /// Switches the open session's operating mode via `session/set_mode`.
  ///
  /// Returns false when the runtime does not support modes, the session has
  /// ended, or the agent rejects the request. A successful call updates
  /// [AcpChatRuntimeState.modeState] from the agent's new state.
  Future<bool> setMode(String modeId) async {
    final modeRuntime = _runtime is AcpModeSwitchApi
        ? _runtime as AcpModeSwitchApi
        : null;
    if (modeRuntime == null) return false;
    if (_closing || isClosed || state.phase == AcpChatPhase.ended) return false;
    try {
      await modeRuntime.setMode(modeId);
      if (!isClosed) emit(state.copyWith(modeState: modeRuntime.modeState));
      _persistSelection();
      return true;
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId mode switch failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  /// Whether this runtime advertises non-model config options.
  bool get supportsConfigOptions => _runtime is AcpConfigOptionApi;

  /// Sets a select config option on the open session.
  ///
  /// Returns false when the runtime does not support config options, the
  /// session has ended, or the agent rejects the request. A successful call
  /// updates [AcpChatRuntimeState.configOptions] from the agent's response.
  Future<bool> setConfigOption(String configId, String value) async {
    final optionRuntime = _runtime is AcpConfigOptionApi
        ? _runtime as AcpConfigOptionApi
        : null;
    if (optionRuntime == null) return false;
    if (_closing || isClosed || state.phase == AcpChatPhase.ended) return false;
    try {
      await optionRuntime.setConfigOption(configId, value);
      if (!isClosed) {
        emit(state.copyWith(configOptions: optionRuntime.configOptions));
      }
      _persistSelection();
      return true;
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId config option $configId failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  /// Sets a boolean config option on the open session.
  Future<bool> setBooleanConfigOption(String configId, bool value) async {
    final optionRuntime = _runtime is AcpConfigOptionApi
        ? _runtime as AcpConfigOptionApi
        : null;
    if (optionRuntime == null) return false;
    if (_closing || isClosed || state.phase == AcpChatPhase.ended) return false;
    try {
      await optionRuntime.setBooleanConfigOption(configId, value);
      if (!isClosed) {
        emit(state.copyWith(configOptions: optionRuntime.configOptions));
      }
      _persistSelection();
      return true;
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId config option $configId failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  /// Applies the seat's stored config options (plus package defaults).
  ///
  /// Runs after the model so an effort pick is not clobbered by the model
  /// switch, and before the first prompt so the turn already sees it. Per
  /// option: a valid stored value wins, then the package default for that
  /// reserved category, then the agent's own current value. A stale value the
  /// agent no longer advertises never blocks the launch.
  Future<void> _applySessionConfig() async {
    if (_sessionConfigApplied) return;
    final options = _readConfigOptions();
    // Nothing advertised yet: leave the flag unset so a later start retries.
    if (options.isEmpty) return;
    _sessionConfigApplied = true;
    for (final option in options) {
      if (option.category == AcpConfigCategory.model) continue;
      final target = _configTarget(option);
      if (target == null) continue;
      final applied = option.isBoolean
          ? option.currentBoolean == (target == 'true')
                ? true
                : await setBooleanConfigOption(option.id, target == 'true')
          : option.currentValue == target
          ? true
          : await setConfigOption(option.id, target);
      if (applied) {
        appLogger.d(
          '[acp-chat] session $sessionId applied config '
          '${option.id}=$target',
        );
      }
    }
  }

  /// The wire value to apply for [option], or null to keep the agent's own.
  String? _configTarget(AcpConfigOption option) {
    final stored = sessionConfig[option.id];
    if (stored != null && _acceptsValue(option, stored)) return stored;
    final fallback = preferenceDefaults[option.category.wireName];
    if (fallback != null && _acceptsValue(option, fallback)) return fallback;
    return null;
  }

  static bool _acceptsValue(AcpConfigOption option, String value) =>
      option.isBoolean
      ? value == 'true' || value == 'false'
      : option.choices.any((choice) => choice.value == value);

  /// Aligns the just-opened agent with the seat's stored mode.
  ///
  /// ACP only reports modes after `session/new`, so the pick is applied here,
  /// before the first prompt. The stored mode wins; a seat that never stored
  /// one (a new session or a row from before the field existed) falls back to
  /// the package default for ACP's `mode` category. A mode the agent does not
  /// advertise is dropped — the seat keeps the agent's own choice rather than
  /// failing the launch. Runs once per cubit: a later attach builds a new one.
  Future<void> _applySessionMode() async {
    if (_sessionModeApplied) return;
    final modeRuntime = _runtime is AcpModeSwitchApi
        ? _runtime as AcpModeSwitchApi
        : null;
    final current = modeRuntime?.modeState;
    // No advertised list yet: leave the flag unset so a later start retries
    // instead of dropping the pick for the life of this cubit.
    if (current == null || current.options.isEmpty) return;
    _sessionModeApplied = true;
    final target =
        _advertisedMode(current, sessionMode.trim()) ??
        _advertisedMode(current, preferenceDefaults['mode']?.trim() ?? '');
    if (target == null) {
      final stored = sessionMode.trim();
      if (stored.isNotEmpty) {
        appLogger.d(
          '[acp-chat] session $sessionId stored mode $stored not advertised',
        );
      }
      return;
    }
    if (current.currentId == target) return;
    try {
      await modeRuntime!.setMode(target);
      appLogger.d('[acp-chat] session $sessionId applied mode $target');
    } on Object catch (error) {
      appLogger.w('[acp-chat] session $sessionId mode $target failed: $error');
    }
  }

  static String? _advertisedMode(AcpModeState state, String id) {
    if (id.isEmpty) return null;
    for (final option in state.options) {
      if (option.id == id) return id;
    }
    return null;
  }

  /// Aligns the just-opened agent with the session's persisted launch model.
  ///
  /// The CLI config is not authoritative for every agent (OpenCode v2 ignores
  /// `opencode.json`'s `model` in ACP mode), so the launch identity is applied
  /// explicitly. A model the agent does not advertise is left alone: the seat
  /// keeps the agent's own selection rather than failing the launch.
  Future<void> _applyLaunchModel() async {
    if (launchModel.trim().isEmpty) return;
    final modelRuntime = _runtime is AcpModelSwitchApi
        ? _runtime as AcpModelSwitchApi
        : null;
    final state = modelRuntime?.modelState;
    if (state == null) return;
    final target = acpModelIdForLaunchRef(
      state: state,
      provider: launchProvider,
      model: launchModel,
    );
    if (target == null || target == state.currentId) return;
    try {
      await modelRuntime!.setModel(target);
      appLogger.d('[acp-chat] session $sessionId applied launch model $target');
    } on Object catch (error) {
      appLogger.w(
        '[acp-chat] session $sessionId launch model $target failed: $error',
      );
    }
  }

  /// Spawns the agent and opens the ACP session.
  ///
  /// On success: subscribes to updates + permissions (before any prompt),
  /// stamps the attention seat idle, and moves to [AcpChatPhase.ready].
  /// A local missing working directory ends the session before spawning, with
  /// [AcpChatStrings.workingDirectoryMissing] copy (the CLI is installed; the
  /// project folder is gone). On [AcpLaunchException]: inline system message +
  /// ended phase.
  /// [AcpAuthenticateException] and authenticate [TimeoutException] use
  /// not-logged-in copy. [acpd.RpcError] from `session/new` uses
  /// session-open-failed copy plus the agent's nested reason when present,
  /// except auth-required (`-32000`), which re-mints the launch credentials
  /// via [authRecovery] and retries once. A successful retry continues through
  /// the normal success wiring; otherwise the session ends with
  /// [AcpChatErrorKind.authRequired] (sign in) or [AcpChatErrorKind.launchFailed]
  /// (the retry itself failed to launch).
  /// Any other failure is logged and ends the session.
  Future<void> start({
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    List<String> additionalDirectories = const [],
  }) async {
    if (state.phase != AcpChatPhase.launching) return;
    _hydrateInFlight ??= _hydrateTranscript();
    await _hydrateInFlight;
    if (_closing || isClosed) return;
    final resume = await _agentSession?.readRecord();
    if (_closing || isClosed) return;
    final resumeId = resume?.sessionId;
    // Resume in the directory the agent session actually lives in. ACP
    // `session/load` requires an exact directory match (OpenCode answers a
    // mismatch with `ACPSessionDirectoryMismatchError`), and the session may
    // have moved since TeamPilot last opened it — e.g. into a git worktree.
    final storedCwd = resume?.cwd?.trim() ?? '';
    final effectiveWorkingDirectory = storedCwd.isNotEmpty
        ? storedCwd
        : workingDirectory;
    if (!await _ensureLocalWorkingDirectory(effectiveWorkingDirectory)) {
      return;
    }
    if (_closing || isClosed) return;
    try {
      _sessionToolDir = sessionToolDir;
      _sessionWorkingDirectory = effectiveWorkingDirectory;
      await _runtime.start(
        tool: tool,
        executable: executable,
        sessionToolDir: sessionToolDir,
        workingDirectory: effectiveWorkingDirectory,
        baseEnv: baseEnv,
        mcpServers: mcpServers,
        permissionPolicy: permissionPolicy,
        resumeSessionId: resumeId,
        additionalDirectories: additionalDirectories,
      );
    } on TimeoutException catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] session $sessionId launch failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      _endWith(
        AcpChatErrorKind.launchFailed,
        _strings?.launchFailed ?? defaultAcpChatStrings.launchFailed,
      );
      return;
    } on acpd.RpcError catch (error, stackTrace) {
      final detail = acpRpcErrorUserDetail(error);
      appLogger.e(
        '[acp-chat] session $sessionId launch failed: $error'
        '${detail == null ? '' : ' ($detail)'}',
        error: error,
        stackTrace: stackTrace,
      );
      // AUTH-required from `session/new` is a credential problem, not a broken
      // session (all ACP CLIs share -32000). Re-mint the launch credentials
      // and retry once; a successful retry falls through to the shared success
      // wiring below, which the retried connection needs just as much as the
      // first attempt did (subscriptions, ready phase, queued prompt flush).
      if (error.code != acpd.ErrorCode.authRequired.code) {
        _endWith(
          AcpChatErrorKind.launchFailed,
          acpSessionOpenFailedCopy(
            prefix:
                _strings?.sessionOpenFailed ??
                defaultAcpChatStrings.sessionOpenFailed,
            detail: detail,
          ),
        );
        return;
      }
      final outcome = await _recoverAuth(
        executable: executable,
        sessionToolDir: sessionToolDir,
        workingDirectory: effectiveWorkingDirectory,
        baseEnv: baseEnv,
        mcpServers: mcpServers,
        permissionPolicy: permissionPolicy,
        resumeSessionId: resumeId,
        additionalDirectories: additionalDirectories,
      );
      if (outcome != _AuthRecoveryOutcome.recovered) {
        final launchFailure = outcome == _AuthRecoveryOutcome.launchFailure;
        _endWith(
          launchFailure
              ? AcpChatErrorKind.launchFailed
              : AcpChatErrorKind.authRequired,
          launchFailure
              ? (_strings?.launchFailed ?? defaultAcpChatStrings.launchFailed)
              : (_strings?.notLoggedIn ?? defaultAcpChatStrings.notLoggedIn),
        );
        return;
      }
    } on AcpAdapterMissingException catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] session $sessionId launch failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      _endWith(
        AcpChatErrorKind.launchFailedAdapter,
        _strings?.launchFailedAdapter ??
            defaultAcpChatStrings.launchFailedAdapter,
      );
      return;
    } on AcpUnsupportedProtocolVersion catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] session $sessionId launch failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      _endWith(
        AcpChatErrorKind.unsupportedProtocolVersion,
        _strings?.unsupportedProtocolVersion ??
            defaultAcpChatStrings.unsupportedProtocolVersion,
      );
      return;
    } on Object catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] session $sessionId launch failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      // Spawn/install/handshake failures have no per-error copy — surface the
      // shared localized launch-failure message, not the raw exception text.
      _endWith(
        AcpChatErrorKind.launchFailed,
        _strings?.launchFailed ?? defaultAcpChatStrings.launchFailed,
      );
      return;
    }
    if (_closing || isClosed) return;
    _updatesSub = _runtime.updates.listen(
      _onUpdate,
      onError: (Object e) {
        appLogger.w('[acp-chat] session $sessionId updates error: $e');
      },
    );
    final handshakeAuth = _runtime.lastAuthNotice;
    _permissionSub = _runtime.permissionRequests.listen(_onPermissionRequest);
    _clientRequestsSub = _runtime.clientRequests.listen(_onClientRequest);
    // Agent process exit (mid-session crash or out-of-turn death): inline
    // system message + ended phase. Attached in the same step as the other
    // subscriptions, after a successful start — a launch failure path has
    // already returned above and does not reach this watcher. The exit-code
    // future never completes for non-process-backed spawn connections. No
    // handle is retained: `handleProcessExited` -> `_endWith` no-ops once the
    // cubit is closed, so a late completion cannot touch torn-down state.
    final agentExitCode = _runtime.agentProcessExitCode;
    if (agentExitCode != null) {
      unawaited(agentExitCode.then(handleProcessExited));
    }
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.done));
    final liveId = _runtime.sessionId;
    if (liveId.isNotEmpty) {
      // Persist the id and the directory we asked for. Agents that can list
      // their sessions re-discover the current cwd on every resume (a session
      // can move), so this is the fallback for agents without `session/list`.
      unawaited(_agentSession?.write(liveId, cwd: effectiveWorkingDirectory));
      _bindBackgroundProbes(sessionToolDir: sessionToolDir, agentId: liveId);
    }
    // Reconcile the agent to the seat's stored selection before the first
    // prompt. The per-control setters persist as they go, so suppress them
    // here and record the fully resolved snapshot once (package defaults
    // included) — that write is what makes the next attach deterministic.
    _applyingSelection = true;
    try {
      await _applyLaunchModel();
      await _applySessionConfig();
      await _applySessionMode();
    } finally {
      _applyingSelection = false;
    }
    _persistSelection();
    emit(
      state.copyWith(
        phase: AcpChatPhase.ready,
        modelState: _readModelState(),
        modeState: _readModeState(),
        configOptions: _readConfigOptions(),
        availableCommands: _readAvailableCommands(),
      ),
    );
    final queued = _queuedPrompt;
    _queuedPrompt = null;
    if (queued != null && queued.serial == _turnSerial) {
      // Flush before replaying handshake auth so a CLI probe `none` cannot
      // land as the first row ahead of the user's already-visible bubble.
      // The prompt owns the connection: a launch reconcile here would take the
      // update stream (`session/load` buffers instead of emitting) and park
      // the turn behind the replay. Defer it to the end of this turn.
      _reconcileAfterTurn = true;
      _dispatchPrompt(
        queued.text,
        queued.serial,
        clientTurnId: queued.clientTurnId,
      );
    } else {
      // A resumed session may have finished out-of-turn work after the last
      // live update; reconcile once so the reopening UI is not stale.
      _reconcileAfterTurn = false;
      unawaited(syncHistory());
    }
    if (handshakeAuth != null) unawaited(_onUpdate(handshakeAuth));
  }

  /// Preflight gate for local launches: returns false (and ends the session
  /// with dedicated copy) when [workingDirectory] is missing.
  ///
  /// Remote launches and hosts without a filesystem probe skip the check. A
  /// stat error (permission denied, transient I/O) is treated as "exists" —
  /// it is not evidence the folder was deleted, and the spawn error path
  /// remains the source of truth there.
  Future<bool> _ensureLocalWorkingDirectory(String workingDirectory) async {
    final exists = localDirectoryExists;
    final cwd = workingDirectory.trim();
    if (exists == null || cwd.isEmpty) return true;
    var isDirectory = true;
    try {
      isDirectory = await exists(cwd);
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId working-directory check failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (_closing || isClosed) return false;
    if (isDirectory) return true;
    appLogger.e(
      '[acp-chat] session $sessionId launch failed: '
      'working directory does not exist: $cwd',
    );
    final missingCopy =
        _strings?.workingDirectoryMissing ??
        defaultAcpChatStrings.workingDirectoryMissing;
    _endWith(AcpChatErrorKind.launchFailed, missingCopy(cwd));
    return false;
  }

  /// Sends one prompt turn. Returns false (and does nothing) when a turn is
  /// already in flight, the session has ended, or the text is blank — the
  /// runtime is strictly sequential.
  bool sendPrompt(String text, {String? clientTurnId}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (state.inTurn || _queuedPrompt != null) return false;
    if (state.phase == AcpChatPhase.ended) return false;
    // Handshake `kind=none` is a CLI probe, not a confirmed logout. Drop it
    // as soon as the user sends so it never sits above the turn.
    _removeAuthNoticeMessage();
    onUserActivity?.call(sessionId);
    _turnSerial++;
    final serial = _turnSerial;
    if (state.phase == AcpChatPhase.launching ||
        !_runtime.isStarted ||
        // A history reconcile owns the connection's update stream; queue the
        // prompt so its live chunks are not swallowed by the replay buffer.
        _historySyncInFlight != null) {
      _queuedPrompt = (
        text: trimmed,
        serial: serial,
        clientTurnId: clientTurnId,
      );
      _showUserMessage(trimmed, clientTurnId: clientTurnId);
      _resetTurnTrackers();
      emit(state.copyWith(inTurn: true, activity: AcpChatActivity.thinking));
      return true;
    }
    _dispatchPrompt(trimmed, serial, clientTurnId: clientTurnId);
    return true;
  }

  /// Flushes a prompt queued behind a history reconcile (mirrors the launch
  /// queue flush in [start]).
  void _maybeFlushQueuedPrompt() {
    if (_closing || isClosed) return;
    final queued = _queuedPrompt;
    if (queued == null) return;
    if (queued.serial != _turnSerial) {
      _queuedPrompt = null;
      return;
    }
    _queuedPrompt = null;
    if (!_runtime.isStarted) return;
    _dispatchPrompt(
      queued.text,
      queued.serial,
      clientTurnId: queued.clientTurnId,
    );
  }

  Future<void> _hydrateTranscript() async {
    List<AiMessage>? loaded;
    try {
      loaded = await _transcript?.loadMessages();
    } on Object catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] session $sessionId history hydrate failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      if (!isClosed) emit(state.copyWith(historyHydrated: true));
      return;
    }
    if (isClosed) return;
    _allowPersist = true;
    if (loaded == null || loaded.isEmpty) {
      emit(state.copyWith(historyHydrated: true));
      return;
    }
    final history = toolBubbles?.refineMessages(loaded) ?? loaded;
    // Existing history is already on disk; the stream only carries changes
    // after this point, so a subscriber never receives the whole transcript.
    _lastStreamedMessages = loaded;
    emit(
      state.copyWith(
        historyHydrated: true,
        messages: mergeHydratedAcpMessages(
          loaded: history,
          live: state.messages,
        ),
      ),
    );
    if (!identical(history, loaded) && !_closing) await _persist();
  }

  /// Durable transaction id → the optimistic user message it produced.
  ///
  /// The bubble keeps its normal `acp-u-…` id: rewind checkpoints key turns by
  /// the transcript id, and a transaction id would never map back after a
  /// replay/version switch.
  final Map<String, String> _clientTurnMessageIds = {};

  String? userMessageIdForClientTurn(String clientTurnId) =>
      _clientTurnMessageIds[clientTurnId];

  void _showUserMessage(String trimmed, {String? clientTurnId}) {
    // An explicit turn id is the transaction's durable dedupe key: skip only
    // when that exact bubble is already present. The text-based dedupe would
    // drop it behind a stale optimistic bubble with the same text (for
    // example after cancelTurn), so the transaction id would never reach the
    // transcript and the probe would wait forever.
    if (clientTurnId != null) {
      final existingId = _clientTurnMessageIds[clientTurnId];
      if (existingId != null &&
          state.messages.any((message) => message.id == existingId)) {
        return;
      }
    } else if (_hasMatchingTipUser(trimmed)) {
      return;
    }
    _restoredBranchTranscript = false;
    final message = _userMessage(trimmed);
    if (clientTurnId != null) {
      _clientTurnMessageIds[clientTurnId] = message.id;
    }
    emit(state.copyWith(messages: [...state.messages, message]));
  }

  bool _hasMatchingTipUser(String trimmed) {
    if (state.messages.isEmpty) return false;
    final tip = state.messages.last;
    if (tip.role != AiRole.user) return false;
    return tip.parts.whereType<AiTextPart>().map((p) => p.text).join() ==
        trimmed;
  }

  void _dispatchPrompt(String trimmed, int serial, {String? clientTurnId}) {
    _showUserMessage(trimmed, clientTurnId: clientTurnId);
    _ignoreLiveTurnUpdates = false;
    _disarmCancelSettle();
    _resetTurnTrackers();
    emit(state.copyWith(inTurn: true, activity: AcpChatActivity.thinking));
    // A turn is in flight: without this the ACP seat sits at `done` for the
    // whole turn and every attention-driven surface reads "starting".
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.working));
    unawaited(
      _recordAndPrompt(trimmed, serial).catchError((
        Object error,
        StackTrace st,
      ) {
        appLogger.e(
          '[acp-chat] session $sessionId prompt failed: $error',
          error: error,
          stackTrace: st,
        );
        // prompt() failures surface through the updates stream as an error
        // stop; a non-emitting failure still clears the turn here.
        return _endTurn();
      }),
    );
  }

  Future<void> _recordAndPrompt(String text, int serial) async {
    await _persist();
    if (_closing || isClosed) return;
    if (serial != _turnSerial) {
      if (state.phase != AcpChatPhase.launching && state.inTurn) {
        await _endTurn();
      }
      return;
    }
    await _runtime.prompt(text);
  }

  /// Cancels the current turn.
  ///
  /// The runtime resolves the in-flight prompt locally with a cancelled stop
  /// (see `AcpSession.cancel`), so the normal `_onStop` path usually ends the
  /// turn within the same event-loop turn. A watchdog covers agents whose
  /// `session/prompt` never comes back; live updates from the abandoned turn
  /// are dropped until the next prompt owns the stream.
  void cancelTurn() {
    if (_closing || isClosed) return;
    // Keep prose produced before Stop; only the abandoned tail is dropped.
    _flushPendingStreamRuns();
    final hadQueued = _queuedPrompt != null;
    _turnSerial++;
    _queuedPrompt = null;
    emit(state.copyWith(pendingClient: null));
    _ignoreLiveTurnUpdates = true;
    _cancelRunningToolCalls();
    if (!_runtime.isStarted) {
      _clearInTurnKeepingPhase();
      unawaited(_persist());
      return;
    }
    _armCancelSettle();
    _runtime.cancel();
    if (hadQueued) {
      // A prompt queued behind launch/history-sync never reached the runtime,
      // so no stop event will arrive; clear the optimistic in-turn state now.
      _clearInTurnKeepingPhase();
      unawaited(_persist());
      // No turn will end, so the deferred launch reconcile has to run here.
      unawaited(_runDeferredHistorySync());
    }
  }

  void _armCancelSettle() {
    _disarmCancelSettle();
    _cancelSettleTimer = Timer(cancelSettleGrace, () {
      _cancelSettleTimer = null;
      if (_closing || isClosed || !state.inTurn) return;
      appLogger.w(
        '[acp-chat] session $sessionId cancel did not settle; ending turn '
        'locally',
      );
      _endTurn();
      unawaited(_persist());
    });
  }

  void _disarmCancelSettle() {
    _cancelSettleTimer?.cancel();
    _cancelSettleTimer = null;
  }

  /// Finalizes in-flight tool cards so a cancelled turn does not leave them
  /// spinning forever (the abandoned turn's completion updates are dropped).
  void _cancelRunningToolCalls() {
    if (isClosed || _runningToolCalls.isEmpty) return;
    final messages = [...state.messages];
    var changed = false;
    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      final parts = [...message.parts];
      var partChanged = false;
      for (var j = 0; j < parts.length; j++) {
        final part = parts[j];
        if (part is! AiToolCallPart) continue;
        if (!_runningToolCalls.contains(part.toolCallId)) continue;
        if (part.status != AiToolCallStatus.running &&
            part.status != AiToolCallStatus.incomplete) {
          continue;
        }
        parts[j] = part.copyWith(status: AiToolCallStatus.cancelled);
        partChanged = true;
      }
      if (partChanged) {
        messages[i] = message.copyWith(parts: parts);
        changed = true;
      }
    }
    _runningToolCalls.clear();
    if (changed) emit(state.copyWith(messages: messages));
  }

  /// Assigns [policy] for subsequent permission requests on the open session.
  void setPermissionPolicy(LaunchSecurityPolicy policy) {
    if (_closing || isClosed) return;
    _runtime.setPermissionPolicy(policy);
  }

  void _clearInTurnKeepingPhase() {
    if (_closing || isClosed) return;
    _disarmCancelSettle();
    _resetTurnTrackers();
    emit(
      state.copyWith(
        inTurn: false,
        pendingClient: null,
        activity: AcpChatActivity.none,
      ),
    );
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.done));
  }

  /// Answers the pending permission card. Returns whether a reply was
  /// delivered to the agent (false when nothing was held or already ended).
  Future<bool> answerPermission(
    AgentPermissionReplyKind kind, {
    Object? alwaysPayload,
  }) async {
    final pending = state.pendingPermission;
    if (pending == null) return false;
    AgentPermissionAlwaysOption? always;
    if (kind == AgentPermissionReplyKind.always) {
      for (final option in pending.always) {
        if (identical(option.payload, alwaysPayload) ||
            option.payload == alwaysPayload) {
          always = option;
          break;
        }
      }
      always ??= pending.always.isEmpty ? null : pending.always.first;
    }
    emit(state.copyWith(pendingClient: null));
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.working));
    final delivered = await _runtime.answerPermission(kind, always: always);
    return delivered != null;
  }

  Future<void> answerAsk(AcpAskHoldReply reply) =>
      _clearPendingThen(() => _runtime.answerAsk(reply));

  Future<void> answerPlan(AcpPlanHoldReply reply) =>
      _clearPendingThen(() => _runtime.answerPlan(reply));

  Future<void> _clearPendingThen(Future<void> Function() run) async {
    emit(state.copyWith(pendingClient: null));
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.working));
    await run();
  }

  /// The agent process died (exit watcher callback). Inline crash message +
  /// ended phase — no global error dialog.
  void handleProcessExited(int exitCode) {
    if (_closing || isClosed || state.phase == AcpChatPhase.ended) return;
    _endWith(
      AcpChatErrorKind.processExited,
      '${_strings?.processExited ?? 'Agent process exited'} ($exitCode)',
    );
  }

  @override
  Future<void> close() async {
    // Mark before killing the agent: `_runtime.close()` awaits process exit,
    // so the watcher fires with 0 while this cubit is still open.
    _closing = true;
    _contentInvalidationTimer?.cancel();
    _contentInvalidationTimer = null;
    _streamPublishTimer?.cancel();
    _streamPublishTimer = null;
    _disarmCancelSettle();
    _stopBackgroundSync();
    await _updatesSub?.cancel();
    await _permissionSub?.cancel();
    await _clientRequestsSub?.cancel();
    _updatesSub = null;
    _permissionSub = null;
    _clientRequestsSub = null;
    final hydrate = _hydrateInFlight;
    try {
      if (hydrate != null) await hydrate;
    } on Object catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] session $sessionId hydrate await failed on close: $error',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      // `_persist` flushes queued stream runs before writing, and no-ops when
      // persistence was never unlocked. Calling it unconditionally keeps that
      // invariant in one place.
      await _persist();
      // The exit watcher holds no handle to cancel, and a never-completing exit
      // future (the common no-crash case) must not keep close pending — its
      // callback is a no-op once the cubit is closed.
      if (state.phase != AcpChatPhase.ended) {
        _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.done));
      }
      await _runtime.close();
    }
    return super.close();
  }

  // ----- update mapping -----

  /// Maps protocol updates onto in-memory messages. Chunks stay in RAM;
  /// tool cards, stops, and system rows rewrite the snapshot.
  Future<void> _onUpdate(AcpSessionUpdate update) async {
    if (_closing || isClosed) return;
    final replaying = _replayMessages != null;
    // The cancelled turn may keep streaming (CodeBuddy auto-retries). Keep the
    // stop/attention/model plumbing alive but drop its content, and let an
    // explicit history replay rebuild the transcript if needed.
    if (!replaying && _ignoreLiveTurnUpdates && _isTurnContentUpdate(update)) {
      return;
    }
    // Live agent output while the watch is armed and no client turn is open:
    // the CLI resumed on its own to handle the finished background task.
    if (!replaying &&
        _backgroundWorkActive &&
        !state.inTurn &&
        (update is AcpMessageChunk && update.role == AcpRole.assistant ||
            update is AcpToolCallUpdate)) {
      if (holdsLeaseForOutOfTurnRun) {
        // The agent reports the end of this run, so hold the lease until it
        // arrives and model the run as an in-flight turn.
        _beginResumedTurn();
      } else {
        // No end-of-run report: this output is the last evidence the watch
        // gets, so release the lease and let it render as normal output.
        _stopBackgroundSync();
      }
    }
    switch (update) {
      case AcpMessageChunk():
        if (isClosed) return;
        if (update.role == AcpRole.user) {
          // Live user bubbles are app-owned (SendPrompt inserts them); a user
          // chunk only appears in a history replay, where it anchors the
          // assistant messages that follow it.
          if (replaying) {
            _flushPendingStreamRuns();
            _appendReplayUserChunk(update.content);
          }
          return;
        }
        if (!replaying) {
          // The handshake probe row can only sit above the first chunk of a
          // turn; scanning the whole transcript for it on every token would
          // reintroduce the per-chunk cost this coalescer removes.
          if (!_seenChunkThisTurn) _removeAuthNoticeMessage();
          _seenChunkThisTurn = true;
        }
        _queueStreamChunk(update);
      case AcpCompactionUpdate():
        if (isClosed) return;
        _flushPendingStreamRuns();
        _applyCompaction(update);
        if (!replaying) unawaited(_persist());
      case AcpToolCallUpdate():
        if (isClosed) return;
        _flushPendingStreamRuns();
        _applyToolCall(update);
        if (!replaying) unawaited(_persist());
      case AcpStop():
        if (isClosed || replaying) return;
        _flushPendingStreamRuns();
        await _onStop(update);
      case AcpOutOfTurnStop():
        if (isClosed || replaying) return;
        unawaited(_onOutOfTurnStop());
      case AcpAuthNotice():
        if (isClosed || replaying) return;
        // `_auth/status_update` is reporting-only. `kind: none` comes from an
        // async `claude auth status --json` probe at initialize / prompt start
        // and is not a confirmed TeamPilot logout — session OAuth under
        // CLAUDE_CONFIG_DIR can still succeed. Never turn that probe into a
        // chat row. A later logged-in notice still drops a stale banner.
        if (update.loggedIn) {
          _removeAuthNoticeMessage();
        }
      case AcpModelStateUpdate():
        if (isClosed) return;
        emit(state.copyWith(modelState: update.state));
      case AcpModeStateUpdate():
        if (isClosed) return;
        emit(state.copyWith(modeState: update.state));
      case AcpConfigOptionsUpdate():
        if (isClosed) return;
        emit(state.copyWith(configOptions: update.options));
      case AcpAvailableCommandsUpdate():
        if (isClosed || update.commands.isEmpty) return;
        emit(
          state.copyWith(availableCommands: _toNativeCommands(update.commands)),
        );
      case AcpUsageUpdate():
        // Context usage is recorded out-of-band for the usage collector; it
        // never becomes a chat row. A history replay re-sends the session's
        // updates, and appending those would mint fresh sequence ids for
        // already-captured samples (duplicates the collector cannot dedupe),
        // so only live updates are persisted.
        if (!replaying) unawaited(_appendUsage(update));
      case AcpSubagentUpdate():
        if (isClosed) return;
        _applySubagent(update);
      case AcpPlan() ||
          AcpTodoListUpdate() ||
          AcpTaskUpdate() ||
          AcpGeneratedImageUpdate():
        if (isClosed) return;
        // Extension rows land after the prose that opened them.
        _flushPendingStreamRuns();
        final folded = foldAcpExtensionNotification(
          messages: _replayMessages ?? state.messages,
          update: update,
          newId: () => 'acp-a-${_uuid.v4()}',
        );
        if (replaying) {
          _replayMessages = folded;
          return;
        }
        emit(state.copyWith(messages: folded));
        unawaited(_persist());
      default:
        break;
    }
  }

  /// Whether [update] carries turn content that must not leak out of a
  /// cancelled turn. Stops, auth notices and model/mode/config state remain
  /// live.
  static bool _isTurnContentUpdate(AcpSessionUpdate update) => switch (update) {
    AcpStop() ||
    AcpOutOfTurnStop() ||
    AcpAuthNotice() ||
    AcpModelStateUpdate() ||
    AcpModeStateUpdate() ||
    AcpConfigOptionsUpdate() ||
    AcpAvailableCommandsUpdate() => false,
    _ => true,
  };

  List<AiMessagePart> _chunkParts(AcpMessageChunk chunk) => [
    chunk.isThought
        ? AiReasoningPart(text: chunk.content)
        : AiTextPart(text: chunk.content),
  ];

  /// Buffers one streamed chunk, or appends it immediately when coalescing is
  /// disabled (default for tests/embedders).
  void _queueStreamChunk(AcpMessageChunk chunk) {
    if (chunkCoalesceWindow <= Duration.zero) {
      _appendMessageParts(_chunkParts(chunk));
      return;
    }
    final last = _pendingStreamRuns.isEmpty ? null : _pendingStreamRuns.last;
    if (last != null && last.isThought == chunk.isThought) {
      last.text.write(chunk.content);
    } else {
      final run = _PendingStreamRun(isThought: chunk.isThought);
      run.text.write(chunk.content);
      _pendingStreamRuns.add(run);
    }
    _chunkFlushTimer ??= Timer(chunkCoalesceWindow, _flushPendingStreamRuns);
  }

  /// Emits the buffered runs as one message update.
  ///
  /// Called by the coalescing timer and before any update whose position
  /// relative to the streamed text matters (tool cards, stops, extension rows,
  /// replay anchors).
  void _flushPendingStreamRuns() {
    _chunkFlushTimer?.cancel();
    _chunkFlushTimer = null;
    if (_pendingStreamRuns.isEmpty) return;
    if (isClosed) {
      _pendingStreamRuns.clear();
      return;
    }
    final parts = <AiMessagePart>[
      for (final run in _pendingStreamRuns)
        run.isThought
            ? AiReasoningPart(text: run.text.toString())
            : AiTextPart(text: run.text.toString()),
    ];
    _pendingStreamRuns.clear();
    _appendMessageParts(parts);
  }

  /// Persists one context-usage sample beside the chat transcript.
  ///
  /// Fire-and-forget: a failed append must never disturb the turn, so it is
  /// logged and dropped.
  Future<void> _appendUsage(AcpUsageUpdate update) async {
    final transcript = _transcript;
    if (transcript == null) return;
    try {
      await transcript.appendUsage(
        sessionId: sessionId,
        used: update.used,
        size: update.size,
        cost: update.cost,
        model: _readModelState()?.currentId,
      );
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId usage append failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Returns the hunks for [update], reusing [existing] when the diffs have not
  /// changed since the last frame for this tool call.
  ///
  /// Every status patch carries the diffs forward, so without this guard a
  /// single edit would re-run the whole-file diff on each pending → inProgress
  /// → completed frame. [existing] is only reused when non-empty, so a part
  /// that lost its hunks still recomputes.
  ///
  /// Large diffs are handed to [computeEditHunks] instead of running Myers on
  /// the UI isolate; [existing] is returned meanwhile and the result is patched
  /// onto the part when it lands (see [_scheduleEditHunks]). A history replay
  /// stays inline: it is already a blocking rebuild, and a late result must not
  /// land in `_replayMessages`.
  List<AiEditHunk> _editHunksFor(
    AcpToolCallUpdate update,
    List<AiEditHunk> existing,
  ) {
    // A patch without diffs says nothing about the edit, so keep what the part
    // already shows instead of clearing it.
    if (update.diffs.isEmpty) return existing;
    final signature = _diffSignature(update.diffs);
    if (existing.isNotEmpty &&
        _editHunkDiffSignature[update.toolCallId] == signature) {
      return existing;
    }
    _editHunkDiffSignature[update.toolCallId] = signature;
    final snapshots = _diffSnapshots(update.diffs);
    if (_replayMessages == null && acpDiffsNeedOffload(snapshots)) {
      _scheduleEditHunks(update.toolCallId, signature, snapshots);
      return existing;
    }
    return acpEditHunksFromDiffs(snapshots);
  }

  static List<ToolDiffSnapshot> _diffSnapshots(List<AcpToolDiff> diffs) => [
    for (final diff in diffs)
      ToolDiffSnapshot(
        path: diff.path,
        newText: diff.newText,
        oldText: diff.oldText,
      ),
  ];

  /// Hands [diffs] to the worker isolate and patches the tool part when done.
  ///
  /// A repeated frame with the same signature is a no-op; a frame with newer
  /// diffs replaces the pending signature, so the older result is discarded
  /// when it lands.
  void _scheduleEditHunks(
    String toolCallId,
    String signature,
    List<ToolDiffSnapshot> diffs,
  ) {
    if (_pendingEditHunkSignature[toolCallId] == signature) return;
    _pendingEditHunkSignature[toolCallId] = signature;
    unawaited(() async {
      List<AiEditHunk> hunks;
      try {
        hunks = await computeEditHunks(diffs);
      } on Object catch (error, stackTrace) {
        appLogger.w(
          '[acp-chat] session $sessionId edit diff failed: $error',
          error: error,
          stackTrace: stackTrace,
        );
        // Let an identical frame retry instead of leaving the card hunk-less.
        if (_editHunkDiffSignature[toolCallId] == signature) {
          _editHunkDiffSignature.remove(toolCallId);
        }
        return;
      } finally {
        if (_pendingEditHunkSignature[toolCallId] == signature) {
          _pendingEditHunkSignature.remove(toolCallId);
        }
      }
      if (_closing || isClosed) return;
      // A newer update replaced the diffs while this ran; its own computation
      // (or inline path) owns the part now. A null entry means the per-turn
      // cache was reset after this computation started — the card is still on
      // screen, so its diff is still worth attaching.
      final current = _editHunkDiffSignature[toolCallId];
      if (current != null && current != signature) return;
      _attachEditHunks(toolCallId, hunks);
    }());
  }

  /// Writes hunks computed off-isolate onto the matching tool part.
  ///
  /// The part is looked up by id in the live transcript (replay never
  /// offloads), so a result that lands after the turn ended still fills in the
  /// card the user is looking at.
  void _attachEditHunks(String toolCallId, List<AiEditHunk> hunks) {
    if (hunks.isEmpty) return;
    final messages = [...state.messages];
    for (var i = messages.length - 1; i >= 0; i--) {
      final message = messages[i];
      if (message.role != AiRole.assistant) break;
      final parts = [...message.parts];
      for (var j = parts.length - 1; j >= 0; j--) {
        final part = parts[j];
        if (part is! AiToolCallPart || part.toolCallId != toolCallId) continue;
        parts[j] = part.copyWith(editHunk: hunks.first, editHunks: hunks);
        messages[i] = message.copyWith(parts: parts);
        emit(state.copyWith(messages: messages));
        unawaited(_persist());
        return;
      }
    }
  }

  /// Cheap fingerprint of [diffs]: path plus each text's length and cached
  /// `String.hashCode`. Comparing text directly would be O(file size) per frame.
  static String _diffSignature(List<AcpToolDiff> diffs) {
    if (diffs.isEmpty) return '';
    final buf = StringBuffer();
    for (final diff in diffs) {
      buf
        ..write(diff.path)
        ..write('|')
        ..write(diff.oldText?.length ?? -1)
        ..write(':')
        ..write(diff.oldText?.hashCode ?? 0)
        ..write('|')
        ..write(diff.newText.length)
        ..write(':')
        ..write(diff.newText.hashCode)
        ..write(';');
    }
    return buf.toString();
  }

  void _applyToolCall(AcpToolCallUpdate update) {
    final childSessionId = update.subagentSessionId?.trim() ?? '';
    if (childSessionId.isNotEmpty) {
      _subagentToolCallBySession[childSessionId] = update.toolCallId;
      _subagentSessionByToolCall[update.toolCallId] = childSessionId;
    }
    final replaying = _replayMessages != null;
    // Cursor's Task tool reports the background launch as a *completed*
    // update whose result is `{isBackground: true}` — the child is still
    // running, the parent tool is not.
    final launchesBackground =
        update.background &&
        (update.status == AcpToolCallStatus.pending ||
            update.status == AcpToolCallStatus.inProgress ||
            update.status == AcpToolCallStatus.completed);
    if (!replaying) {
      switch (update.status) {
        case AcpToolCallStatus.pending:
        case AcpToolCallStatus.inProgress:
          _runningToolCalls.add(update.toolCallId);
        case AcpToolCallStatus.completed:
        case AcpToolCallStatus.failed:
          _runningToolCalls.remove(update.toolCallId);
        case null:
          break;
      }
      if (launchesBackground && !_cursorSubagentsSettled) {
        _turnHadBackgroundToolCall = true;
        _cursorSubagentsSettled = false;
        _turnBackgroundLabel = _backgroundLabelOf(update);
      }
    } else if (launchesBackground) {
      _replayedBackgroundToolCalls.add(update.toolCallId);
    }
    final activity = replaying ? AcpChatActivity.none : _turnActivity();
    List<AiMessage> bindPendingSubagent(List<AiMessage> messages) {
      final childId = _subagentSessionByToolCall[update.toolCallId];
      if (childId == null) return messages;
      return _bindSubagentToMessages(messages, update.toolCallId, childId) ??
          messages;
    }

    // Upsert onto the last assistant message's matching tool part; a new
    // toolCallId appends a fresh part (tool card).
    final messages = [...(_replayMessages ?? state.messages)];
    for (var i = messages.length - 1; i >= 0; i--) {
      final message = messages[i];
      if (message.role != AiRole.assistant) break;
      final parts = [...message.parts];
      var matched = false;
      for (var j = parts.length - 1; j >= 0; j--) {
        final part = parts[j];
        if (part is AiToolCallPart && part.toolCallId == update.toolCallId) {
          final bubble = _bubbleFor(update, existing: part);
          final hunks = _editHunksFor(update, part.effectiveEditHunks);
          parts[j] = part.copyWith(
            toolName: bubble?.toolName ?? update.title ?? part.toolName,
            status: _mapToolStatus(update.status) ?? part.status,
            isError: update.status == AcpToolCallStatus.failed || part.isError,
            args: bubble != null ? bubble.args : (update.args ?? part.args),
            result: update.result ?? part.result,
            category: _categoryFor(update, bubble, part.category),
            locations: _locationsFor(update, part.locations),
            editHunk: hunks.isEmpty ? null : hunks.first,
            editHunks: hunks,
          );
          matched = true;
          break;
        }
      }
      if (matched) {
        messages[i] = message.copyWith(parts: parts);
        _emitToolCallMessages(
          bindPendingSubagent(messages),
          activity,
          replaying,
        );
        return;
      }
      // No match in this message yet — append if it is the tip.
      if (i == messages.length - 1) {
        final bubble = _bubbleFor(update);
        final hunks = _editHunksFor(update, const []);
        messages[i] = message.copyWith(
          parts: [
            ...parts,
            AiToolCallPart(
              toolCallId: update.toolCallId,
              toolName: bubble?.toolName ?? update.title ?? update.toolCallId,
              status:
                  _mapToolStatus(update.status) ?? AiToolCallStatus.incomplete,
              args: bubble != null ? bubble.args : update.args,
              result: update.result,
              category:
                  _categoryFor(update, bubble) ?? AiToolCallCategory.other,
              locations: _locationsFor(update, const []),
              editHunk: hunks.isEmpty ? null : hunks.first,
              editHunks: hunks,
            ),
          ],
        );
        _emitToolCallMessages(
          bindPendingSubagent(messages),
          activity,
          replaying,
        );
        return;
      }
    }
    // No assistant message to attach to — start one.
    final childId = _subagentSessionByToolCall[update.toolCallId];
    final bubble = _bubbleFor(update);
    final hunks = _editHunksFor(update, const []);
    _appendMessageParts([
      AiToolCallPart(
        toolCallId: update.toolCallId,
        toolName: bubble?.toolName ?? update.title ?? update.toolCallId,
        status: _mapToolStatus(update.status) ?? AiToolCallStatus.incomplete,
        args: bubble != null ? bubble.args : update.args,
        result: update.result,
        category: childId == null
            ? (_categoryFor(update, bubble) ?? AiToolCallCategory.other)
            : AiToolCallCategory.subagent,
        subagentSessionId: childId,
        locations: _locationsFor(update, const []),
        editHunk: hunks.isEmpty ? null : hunks.first,
        editHunks: hunks,
      ),
    ]);
  }

  /// Upserts a compaction boundary by id onto the tip assistant message.
  ///
  /// The started frame creates the divider; the completed frame patches the
  /// same part, so a compaction never appends twice or leaks its summary into
  /// the reply prose.
  void _applyCompaction(AcpCompactionUpdate update) {
    final replaying = _replayMessages != null;
    final messages = [...(_replayMessages ?? state.messages)];
    for (var i = messages.length - 1; i >= 0; i--) {
      final message = messages[i];
      if (message.role != AiRole.assistant) break;
      final parts = [...message.parts];
      for (var j = parts.length - 1; j >= 0; j--) {
        final part = parts[j];
        if (part is! AiCompactionPart ||
            part.compactionId != update.compactionId) {
          continue;
        }
        parts[j] = _mergeCompaction(part, update);
        messages[i] = message.copyWith(parts: parts);
        _emitCompaction(messages, replaying);
        return;
      }
    }
    _appendMessageParts([_mergeCompaction(null, update)]);
  }

  void _emitCompaction(List<AiMessage> messages, bool replaying) {
    if (replaying) {
      _replayMessages = messages;
      return;
    }
    emit(state.copyWith(messages: messages));
  }

  static AiCompactionPart _mergeCompaction(
    AiCompactionPart? existing,
    AcpCompactionUpdate update,
  ) {
    final summary = update.summaryAppend != null
        ? '${existing?.summary ?? ''}${update.summaryAppend}'
        : (update.summary ?? existing?.summary ?? '');
    return AiCompactionPart(
      compactionId: update.compactionId,
      status: update.status == null
          ? (existing?.status ?? AiCompactionStatus.inProgress)
          : _mapCompactionStatus(update.status!),
      summary: summary,
      error: update.error ?? existing?.error,
    );
  }

  static AiCompactionStatus _mapCompactionStatus(AcpCompactionStatus status) =>
      switch (status) {
        AcpCompactionStatus.inProgress => AiCompactionStatus.inProgress,
        AcpCompactionStatus.completed => AiCompactionStatus.completed,
        AcpCompactionStatus.failed => AiCompactionStatus.failed,
        AcpCompactionStatus.cancelled => AiCompactionStatus.cancelled,
        AcpCompactionStatus.other => AiCompactionStatus.other,
      };

  /// Adapts a tool update onto this agent's bubble resolvers.
  ///
  /// Status-only patches return null so a later completion cannot replace a
  /// shell card with the human title.
  AcpToolBubble? _bubbleFor(
    AcpToolCallUpdate update, {
    AiToolCallPart? existing,
  }) {
    final adapter = toolBubbles;
    if (adapter == null) return null;
    if (update.toolName == null &&
        update.title == null &&
        update.args == null) {
      return null;
    }
    return adapter.adapt(
      name: update.toolName ?? existing?.toolName ?? update.title ?? '',
      title: update.title,
      args: update.args ?? existing?.args,
    );
  }

  /// Resolves a tool card's category.
  ///
  /// The agent's mapper wins; the protocol `kind` fills in when the mapper
  /// declines (or no mapper is installed); and a patch carrying neither keeps
  /// the category the card already shows.
  AiToolCallCategory? _categoryFor(
    AcpToolCallUpdate update,
    AcpToolBubble? bubble, [
    AiToolCallCategory? previous,
  ]) {
    final mapped = bubble?.category;
    if (mapped != null && mapped != AiToolCallCategory.other) return mapped;
    final fromKind = _categoryFromKind(update.kind);
    if (fromKind != AiToolCallCategory.other) return fromKind;
    return previous ?? mapped;
  }

  /// ACP's `kind` says what the call does; [AiToolCallCategory] is the client's
  /// coarser vocabulary for the same thing.
  ///
  /// File search maps to read (that category covers glob/grep/list) while
  /// fetch maps to search (web search/fetch), matching the enum's comments.
  static AiToolCallCategory _categoryFromKind(AcpToolKind? kind) =>
      switch (kind) {
        AcpToolKind.read || AcpToolKind.search => AiToolCallCategory.read,
        AcpToolKind.edit ||
        AcpToolKind.delete ||
        AcpToolKind.move => AiToolCallCategory.edit,
        AcpToolKind.execute => AiToolCallCategory.command,
        AcpToolKind.fetch => AiToolCallCategory.search,
        AcpToolKind.think ||
        AcpToolKind.switchMode ||
        AcpToolKind.other ||
        null => AiToolCallCategory.other,
      };

  /// Files reported by this update; an empty list keeps what the card shows,
  /// because a status-only patch says nothing about them.
  static List<AiToolLocation> _locationsFor(
    AcpToolCallUpdate update,
    List<AiToolLocation> existing,
  ) {
    if (update.locations.isEmpty) return existing;
    return [
      for (final location in update.locations)
        AiToolLocation(path: location.path, line: location.line),
    ];
  }

  void _emitToolCallMessages(
    List<AiMessage> messages,
    AcpChatActivity activity,
    bool replaying,
  ) {
    if (replaying) {
      _replayMessages = messages;
      return;
    }
    emit(state.copyWith(messages: messages, activity: activity));
  }

  AiToolCallStatus? _mapToolStatus(AcpToolCallStatus? status) =>
      switch (status) {
        null => null,
        AcpToolCallStatus.pending => AiToolCallStatus.incomplete,
        AcpToolCallStatus.inProgress => AiToolCallStatus.running,
        AcpToolCallStatus.completed => AiToolCallStatus.complete,
        AcpToolCallStatus.failed => AiToolCallStatus.complete,
      };

  Future<void> _onStop(AcpStop stop) async {
    switch (stop.kind) {
      case AcpStopKind.cancelled:
        // User cancel: silent (spec).
        await _persist();
        await _endTurn();
      case AcpStopKind.endTurn:
      case AcpStopKind.aborted:
      case AcpStopKind.maxTokens:
        await _persist();
        await _endTurn();
      case AcpStopKind.error:
      case AcpStopKind.authRequired:
        final text = stop.kind == AcpStopKind.authRequired
            ? (_strings?.notLoggedIn ?? defaultAcpChatStrings.notLoggedIn)
            : (stop.message == null || stop.message!.isEmpty
                  ? (_strings?.turnFailed ?? 'Turn failed')
                  : '${_strings?.turnFailed ?? 'Turn failed'}: ${stop.message}');
        _appendSystemMessage(text);
        await _persist();
        await _endTurn();
    }
  }

  @visibleForTesting
  void debugSetMessagesForTest(List<AiMessage> messages) {
    emit(state.copyWith(messages: messages, inTurn: true));
  }

  @visibleForTesting
  Future<void> debugEndTurnForTest() => _endTurn();

  /// Ends the visible turn.
  ///
  /// [skipCheckpoint] is set for a run the client did not start (the agent's
  /// own follow-up after a background task): it has no user message to anchor
  /// a rewind checkpoint to.
  Future<void> _endTurn({bool skipCheckpoint = false}) async {
    if (_closing || isClosed) return;
    final wasInTurn = state.inTurn;
    final callback = onTurnCheckpoint;
    final messageId = state.messages.isEmpty ? '' : state.messages.last.id;
    String userMessageId = '';
    for (final message in state.messages.reversed) {
      if (message.role != AiRole.user) continue;
      userMessageId = message.id;
      break;
    }
    // Snapshot before idle. Attention done and inTurn false start the
    // follow-up drain, which must not write the next turn into this commit.
    if (!skipCheckpoint &&
        wasInTurn &&
        callback != null &&
        messageId.isNotEmpty) {
      try {
        await callback(
          messageId,
          userMessageId,
          _runtime.sessionId,
        ).timeout(const Duration(seconds: 60));
      } on Object catch (error, stackTrace) {
        appLogger.e(
          '[acp-chat] session $sessionId turn checkpoint failed: $error',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    if (_closing || isClosed) return;
    _disarmCancelSettle();
    final hadBackground = _turnHadBackgroundToolCall;
    final backgroundLabel = _turnBackgroundLabel;
    _resetTurnTrackers();
    emit(
      state.copyWith(
        inTurn: false,
        phase: AcpChatPhase.idle,
        pendingClient: null,
        activity: AcpChatActivity.none,
      ),
    );
    // Attention done after inTurn is false so sync consumers (and ChatCubit's
    // attention-driven sessionActivities recompute) do not read a stale turn.
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.done));
    // Flush the last stream patch and persist the final transcript before the
    // idle/background branches return. The invalidation is only a reconciliation
    // hint; the live subscriber already merged the streamed messages.
    await _persist();
    _flushStreamSnapshot(cancelTimer: true);
    _scheduleContentInvalidation();
    // The turn is over but a background shell it launched is still running:
    // ACP goes silent, so watch the agent's history and hold the seat lease so
    // the UI shows "background work running" instead of `done`.
    if (_backgroundWorkActive) {
      // Text the just-finished turn produced arrived live and is already in the
      // transcript, so it must not be read as out-of-turn progress (a follow-up
      // prompt sent while a background task runs would otherwise end the watch).
      _backgroundBaselineTextLen = _assistantTextLen(state.messages);
    }
    if (_reconcileAfterTurn) {
      // [start] skipped the launch reconcile because the first prompt owned the
      // connection. Run it now that the turn is over, and arm a background
      // watch only after it settles: the reconcile replays pre-attach work, and
      // doing it after the arm would read that text as the watched task ending.
      unawaited(
        _runDeferredHistorySync().whenComplete(() {
          if (_closing || isClosed) return;
          if (hadBackground &&
              !_cursorSubagentsSettled &&
              !_backgroundWorkActive) {
            _armBackgroundWatch(label: backgroundLabel);
          }
        }),
      );
      return;
    }
    if (hadBackground && !_cursorSubagentsSettled) {
      _armBackgroundWatch(label: backgroundLabel);
    }
  }

  /// Binds a child session to its parent tool card and tracks liveness.
  void _applySubagent(AcpSubagentUpdate update) {
    final id = update.subagentSessionId.trim();
    if (id.isEmpty) return;
    final explicitToolCallId = update.toolCallId?.trim() ?? '';
    if (explicitToolCallId.isNotEmpty) {
      _subagentToolCallBySession[id] = explicitToolCallId;
      _subagentSessionByToolCall[explicitToolCallId] = id;
    }
    final toolCallId = explicitToolCallId.isNotEmpty
        ? explicitToolCallId
        : _subagentToolCallBySession[id];
    final replaying = _replayMessages != null;
    final bound = toolCallId == null
        ? null
        : _bindSubagentToMessages(
            _replayMessages ?? state.messages,
            toolCallId,
            id,
          );
    if (replaying) {
      if (bound != null) _replayMessages = bound;
      return;
    }
    if (bound != null) {
      emit(state.copyWith(messages: bound));
      unawaited(_persist());
    }
    if (update.terminal) {
      if (!_liveSubagents.containsKey(id)) return;
      _liveSubagents.remove(id);
      if (_liveSubagents.isNotEmpty) {
        _armBackgroundWatch(label: _liveSubagentLabel());
        return;
      }
      _cursorSubagentsSettled = true;
      _turnHadBackgroundToolCall = false;
      _stopBackgroundSync();
      return;
    }
    final label = _subagentLabel(update);
    _liveSubagents[id] = label ?? _liveSubagents[id] ?? '';
    _cursorSubagentsSettled = false;
    if (state.inTurn) {
      _turnHadBackgroundToolCall = true;
      if (label != null && label.isNotEmpty) _turnBackgroundLabel = label;
      return;
    }
    _armBackgroundWatch(label: label ?? _liveSubagentLabel());
  }

  List<AiMessage>? _bindSubagentToMessages(
    List<AiMessage> messages,
    String toolCallId,
    String childId,
  ) {
    if (toolCallId.isEmpty || childId.isEmpty) return null;
    for (var i = messages.length - 1; i >= 0; i--) {
      final message = messages[i];
      if (message.role != AiRole.assistant) break;
      final parts = [...message.parts];
      for (var j = parts.length - 1; j >= 0; j--) {
        final part = parts[j];
        if (part is! AiToolCallPart || part.toolCallId != toolCallId) continue;
        final existing = part.subagentSessionId?.trim() ?? '';
        if (existing.isNotEmpty && existing != childId) return null;
        if (existing == childId &&
            part.category == AiToolCallCategory.subagent) {
          return null;
        }
        parts[j] = part.copyWith(
          category: AiToolCallCategory.subagent,
          subagentSessionId: childId,
        );
        return [
          ...messages.sublist(0, i),
          message.copyWith(parts: parts),
          ...messages.sublist(i + 1),
        ];
      }
    }
    return null;
  }

  String? _subagentLabel(AcpSubagentUpdate update) {
    final task = update.task?.trim();
    if (task != null && task.isNotEmpty) return task;
    final name = update.name?.trim();
    if (name != null && name.isNotEmpty) return name;
    return null;
  }

  String? _liveSubagentLabel() {
    for (final label in _liveSubagents.values) {
      final trimmed = label.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return _turnBackgroundLabel;
  }

  /// Runs the launch reconcile that [start] skipped for a queued first prompt.
  ///
  /// Only fires once per skipped launch, and only when nothing else owns the
  /// connection: [syncHistory] itself no-ops while a turn is in flight or when
  /// a reconcile is already running.
  Future<void> _runDeferredHistorySync() {
    _reconcileAfterTurn = false;
    return syncHistory();
  }

  // ----- out-of-turn history reconciliation -----

  /// Reconciles the agent's own record of the session with the app transcript.
  ///
  /// ACP v1 sends no `session/update` after a turn ends, so the agent's
  /// summary of out-of-turn work only exists on the agent side. When the CLI
  /// keeps a readable transcript ([AcpBackgroundTranscriptSource]) only the
  /// appended records are parsed; otherwise this replays the session through
  /// `session/load` (idempotent: matched messages keep their ids and are
  /// replaced with the replayed, possibly longer, parts).
  ///
  /// No-ops while a turn is in flight, after the session ended, or when
  /// neither a transcript nor [AcpHistorySyncApi] is available.
  Future<void> syncHistory() async {
    if (_restoredBranchTranscript) return;
    final runtime = _runtime;
    if (runtime is! AcpHistorySyncApi && _backgroundTranscript == null) return;
    if (_closing || isClosed) return;
    if (state.inTurn || state.phase == AcpChatPhase.ended) return;
    final inFlight = _historySyncInFlight;
    if (inFlight != null) return inFlight;
    final serial = _turnSerial;
    final future = _runHistorySync(runtime, serial);
    _historySyncInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_historySyncInFlight, future)) {
        _historySyncInFlight = null;
        _maybeFlushQueuedPrompt();
      }
    }
  }

  Future<void> _runHistorySync(AcpSessionRuntimeApi runtime, int serial) async {
    final transcript = _backgroundTranscript;
    if (transcript != null && await _tryTranscriptSync(transcript, serial)) {
      return;
    }
    // [AcpHistorySyncApi] is a sibling interface, not a supertype of
    // [AcpSessionRuntimeApi] — an `is` check alone cannot promote here.
    if (runtime is! AcpHistorySyncApi) return;
    final historySync = runtime as AcpHistorySyncApi;

    List<AcpSessionUpdate> updates;
    try {
      updates = await historySync.loadHistory();
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId history sync failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return;
    }
    if (_closing || isClosed) return;
    if (serial != _turnSerial || state.inTurn) return;
    if (updates.isEmpty) return;
    // Do not let live text land in the replay buffer if a queued run is still
    // waiting for its coalescing window.
    _flushPendingStreamRuns();
    _replayMessages = <AiMessage>[];
    _replayedBackgroundToolCalls.clear();
    List<AiMessage> rebuilt;
    try {
      for (final update in updates) {
        await _onUpdate(update);
      }
    } finally {
      _flushPendingStreamRuns();
      rebuilt = _replayMessages ?? const <AiMessage>[];
      _replayMessages = null;
    }
    if (_closing || isClosed) return;
    if (serial != _turnSerial || state.inTurn) return;
    if (rebuilt.isEmpty) return;
    _noteBackgroundProgress(rebuilt);
    final merged = _mergeReplayedHistory(
      current: state.messages,
      replayed: rebuilt,
    );
    if (_messageShapeEqual(merged, state.messages)) return;
    emit(state.copyWith(messages: merged));
    unawaited(_persist());
  }

  /// Whether [reloadSession] can take the in-place path right now.
  ///
  /// Checked before a rewind decides to restore the work tree under a live
  /// agent: when this is false the caller keeps the stop-first order.
  bool get canReloadSession => reloadSessionBlocker == null;

  /// Why [reloadSession] cannot take the in-place path, or null when it can.
  ///
  /// Diagnostic only — the token lands in the `[rewind]` log, where a silent
  /// refusal would otherwise be indistinguishable from a missing session id.
  String? get reloadSessionBlocker {
    final reload = _runtime is AcpSessionReloadApi
        ? _runtime as AcpSessionReloadApi
        : null;
    if (reload == null) return 'runtime-cannot-reload';
    if (!reload.supportsSessionReload) return 'agent-cannot-reload';
    if (_closing) return 'closing';
    if (isClosed) return 'closed';
    // `idle` is the state an edit always finds: the previous turn just ended.
    // `ready` only holds before a fresh runtime's first prompt.
    final phase = state.phase;
    if (phase != AcpChatPhase.ready && phase != AcpChatPhase.idle) {
      return 'phase-${phase.name}';
    }
    if (state.inTurn) return 'in-turn';
    if (_queuedPrompt != null) return 'prompt-queued';
    return null;
  }

  /// Switches this seat to [nativeSessionId] on the live agent process.
  ///
  /// Rewind version switching restores the seat work tree to another branch and
  /// needs the agent on that branch's own session. Loading it in place keeps
  /// the process — and the ~3s `initialize` a relaunch pays for — alive.
  ///
  /// The transcript is replaced by the target session's own replay: the
  /// previous branch's rows must not survive a switch. Returns false when the
  /// runtime cannot switch in place or the switch failed, so the caller falls
  /// back to stop + relaunch.
  Future<bool> reloadSession(String nativeSessionId) async {
    if (!canReloadSession) return false;
    final reload = _runtime as AcpSessionReloadApi;
    final target = nativeSessionId.trim();
    if (target.isEmpty) return false;
    final inFlight = _historySyncInFlight;
    if (inFlight != null) {
      // A reconcile owns the update stream; let it settle before rebinding.
      try {
        await inFlight;
      } on Object {
        // A failed reconcile must not block the switch.
      }
    }
    if (_closing || isClosed || state.inTurn) return false;
    final serial = ++_turnSerial;
    final List<AcpSessionUpdate> updates;
    try {
      updates = await reload.reloadSession(target);
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId switch to $target failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
    if (_closing || isClosed || serial != _turnSerial) return false;
    _flushPendingStreamRuns();
    _ignoreLiveTurnUpdates = false;
    _runningToolCalls.clear();
    _replayedBackgroundToolCalls.clear();
    _replayMessages = <AiMessage>[];
    List<AiMessage> rebuilt;
    try {
      for (final update in updates) {
        await _onUpdate(update);
      }
    } finally {
      _flushPendingStreamRuns();
      rebuilt = _replayMessages ?? const <AiMessage>[];
      _replayMessages = null;
    }
    if (_closing || isClosed) return false;
    _rebindAfterSessionSwitch();
    // The rewind restored this branch's own transcript before asking for the
    // switch. The agent's session is append-only and may replay turns that
    // belong to another branch, so the restored snapshot is authoritative:
    // it keeps the branch's exact rows and the user message ids that rewind
    // checkpoints are keyed by.
    final rekeyed = await _preferRestoredTranscript(rebuilt);
    if (_closing || isClosed) return false;
    emit(
      state.copyWith(
        messages: rekeyed,
        modelState: _readModelState(),
        modeState: _readModeState(),
        configOptions: _readConfigOptions(),
        availableCommands: _readAvailableCommands(),
      ),
    );
    await _applyLaunchModel();
    // A switched agent session comes back with the agent's own mode/config;
    // re-align it to the seat's stored selection like a fresh attach.
    _sessionConfigApplied = false;
    _sessionModeApplied = false;
    _applyingSelection = true;
    try {
      await _applySessionConfig();
      await _applySessionMode();
    } finally {
      _applyingSelection = false;
    }
    _persistSelection();
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.done));
    _restoredBranchTranscript = true;
    unawaited(_persist());
    return true;
  }

  /// Uses the restored branch transcript after a version switch.
  ///
  /// Falls back to [rebuilt] when no snapshot is on disk (first bind) so the
  /// replay still paints the conversation.
  Future<List<AiMessage>> _preferRestoredTranscript(
    List<AiMessage> rebuilt,
  ) async {
    final transcript = _transcript;
    if (transcript == null) return rebuilt;
    List<AiMessage> persisted;
    try {
      persisted = await transcript.loadMessages();
    } on Object {
      return rebuilt;
    }
    return persisted.isEmpty ? rebuilt : persisted;
  }

  /// Re-points the out-of-turn evidence sources at the session the seat now
  /// owns; they are keyed by the agent session id and would otherwise keep
  /// reading the branch that was just switched away from.
  void _rebindAfterSessionSwitch() {
    _stopBackgroundSync();
    _backgroundTranscript = null;
    _backgroundLiveness = null;
    final liveId = _runtime.sessionId;
    if (liveId.isEmpty) return;
    unawaited(_agentSession?.write(liveId, cwd: _sessionWorkingDirectory));
    if (_sessionToolDir.isEmpty) return;
    _bindBackgroundProbes(sessionToolDir: _sessionToolDir, agentId: liveId);
  }

  /// Binds the optional out-of-turn evidence sources once the agent session id
  /// is known: the transcript tail reader (Claude) and the liveness probe
  /// (Cursor), both scoped to the CLI's isolated config dir.
  void _bindBackgroundProbes({
    required String sessionToolDir,
    required String agentId,
  }) {
    _bindBackgroundTranscript(sessionToolDir: sessionToolDir, agentId: agentId);
    if (_backgroundLiveness != null) return;
    final livenessFactory = _backgroundLivenessFactory;
    if (livenessFactory == null) return;
    try {
      _backgroundLiveness = livenessFactory(
        sessionToolDir: sessionToolDir,
        sessionId: agentId,
      );
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId liveness probe failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _bindBackgroundTranscript({
    required String sessionToolDir,
    required String agentId,
  }) {
    if (_backgroundTranscript != null) return;
    final factory = _backgroundTranscriptFactory;
    if (factory == null) return;
    try {
      _backgroundTranscript = factory(
        sessionToolDir: sessionToolDir,
        sessionId: agentId,
      );
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId transcript source failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Reads the agent's transcript incrementally.
  ///
  /// Returns false when this session has no readable transcript (the caller
  /// then reconciles through `session/load`), true when the reconcile is done
  /// — including the common "nothing changed" reconcile.
  Future<bool> _tryTranscriptSync(
    AcpBackgroundTranscriptSource source,
    int serial,
  ) async {
    AcpBackgroundTranscriptResult? result;
    try {
      result = await source.refresh();
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-chat] session $sessionId transcript sync failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
    if (result == null) {
      // The source could not locate the file: the caller falls back to
      // `session/load` for this reconcile.
      return false;
    }
    if (_closing || isClosed) return true;
    if (serial != _turnSerial || state.inTurn) return true;
    if (!result.changed || result.messages.isEmpty) return true;
    _replayedBackgroundToolCalls
      ..clear()
      ..addAll(_backgroundToolCallIdsOf(result.messages));
    _noteBackgroundProgress(result.messages);
    final merged = _mergeReplayedHistory(
      current: state.messages,
      replayed: result.messages,
    );
    if (_messageShapeEqual(merged, state.messages)) return true;
    emit(state.copyWith(messages: merged));
    unawaited(_persist());
    return true;
  }

  /// A short description of a background tool call, preferring the tool's own
  /// `description` (Cursor / Claude Shell) and falling back to its title.
  String? _backgroundLabelOf(AcpToolCallUpdate update) {
    final description = update.args?['description'];
    if (description is String && description.trim().isNotEmpty) {
      return description.trim();
    }
    final title = update.title?.trim();
    return (title == null || title.isEmpty) ? null : title;
  }

  /// True when the tool part launched work that outlives the parent turn.
  ///
  /// Cursor Task puts `isBackground` on the result, not the args.
  bool _toolPartIsBackground(AiToolCallPart part) {
    final args = part.args;
    if (args != null &&
        (args['run_in_background'] == true || args['background'] == true)) {
      return true;
    }
    final result = part.result;
    return result is Map && result['isBackground'] == true;
  }

  /// Background tool-call ids carried by transcript messages, so the
  /// multi-task heuristic in [_noteBackgroundProgress] works without an ACP
  /// replay buffer.
  Set<String> _backgroundToolCallIdsOf(List<AiMessage> messages) {
    final ids = <String>{};
    for (final message in messages) {
      for (final part in message.parts) {
        if (part is! AiToolCallPart) continue;
        if (!_toolPartIsBackground(part)) continue;
        ids.add(part.toolCallId);
      }
    }
    return ids;
  }

  /// Arms the out-of-turn watch and the seat keep-alive after a turn that
  /// launched a background tool call. Idempotent while a watch is live.
  ///
  /// The watch is event-driven: out-of-turn `session/update` frames and the
  /// agent's `session_end` end it. No history is requested while it runs.
  void _armBackgroundWatch({String? label}) {
    if (_closing || isClosed) return;
    if (!_backgroundWorkActive) {
      _backgroundWorkActive = true;
      _backgroundFirstReplay = true;
      // Baseline is the live transcript's assistant text at `end_turn` (which
      // already includes the launch acknowledgement). The next replay must
      // only differ by text the agent wrote after the shell finished.
      _backgroundBaselineTextLen = _assistantTextLen(state.messages);
      _backgroundKnownBgIds.clear();
    }
    _seatLeases?.acquireBackgroundTask(
      sessionId: sessionId,
      memberId: seatMemberId,
      leaseId: backgroundLeaseId,
      acquiredAt: DateTime.now(),
      label: label ?? _liveSubagentLabel(),
    );
    _backgroundSyncStartedAt ??= DateTime.now();
    _scheduleBackgroundExpiry();
  }

  /// Drains [AcpChatRuntimeState]'s background watch from a replay: a new
  /// background tool-call id means another task started (keep watching);
  /// otherwise new assistant text means the agent resumed because the shell
  /// finished, so the watch ends and the lease is released.
  void _noteBackgroundProgress(List<AiMessage> replayed) {
    if (!_backgroundWorkActive) return;
    final textLen = _assistantTextLen(replayed);
    final replayBgIds = _replayedBackgroundToolCalls;
    final newBgIds = replayBgIds.difference(_backgroundKnownBgIds);
    final baseline = _backgroundBaselineTextLen;

    if (_backgroundFirstReplay) {
      _backgroundFirstReplay = false;
      _backgroundKnownBgIds.addAll(replayBgIds);
      // One bg id is the task armed by this watch; more than one means the
      // agent already finished it and launched another before the first reconcile.
      if (replayBgIds.length > 1) {
        _backgroundBaselineTextLen = textLen;
        return;
      }
      if (baseline != null && textLen > baseline && _liveSubagents.isEmpty) {
        _noteResumedRun(textLen);
      }
      return;
    }

    if (newBgIds.isNotEmpty) {
      _backgroundKnownBgIds.addAll(newBgIds);
      _backgroundBaselineTextLen = textLen;
      return;
    }
    if (baseline == null) {
      _backgroundBaselineTextLen = textLen;
      return;
    }
    if (textLen > baseline && _liveSubagents.isEmpty) {
      _noteResumedRun(textLen);
    }
  }

  /// The agent's out-of-turn output grew: the watched background task finished
  /// and the agent resumed to handle its notification.
  ///
  /// That resumed run is a **turn in flight**, not idle background work: the
  /// agent is answering (and may keep the CLI busy long after its first
  /// token), so the seat turns "working" and new input queues behind it.
  /// [_onOutOfTurnStop] ends it when the CLI reports the run's end; the
  /// baseline moves meanwhile so the run's own growth does not look like
  /// completion again.
  ///
  /// Without such a report the resumed output is the last evidence this watch
  /// will get, so the watch ends there as before.
  void _noteResumedRun(int textLen) {
    if (!holdsLeaseForOutOfTurnRun) {
      _stopBackgroundSync();
      return;
    }
    _backgroundBaselineTextLen = textLen;
    _beginResumedTurn();
  }

  /// Marks the agent's self-started run as an in-flight turn.
  ///
  /// It has no `session/prompt` of ours, but from the operator's side it is the
  /// same state: the agent is working, input belongs behind it, and the seat
  /// must stay reclaim-protected until the run ends.
  void _beginResumedTurn() {
    if (_closing || isClosed || _resumedRunActive) return;
    _resumedRunActive = true;
    emit(
      state.copyWith(
        inTurn: true,
        activity: state.activity == AcpChatActivity.none
            ? AcpChatActivity.thinking
            : state.activity,
      ),
    );
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.working));
  }

  int _assistantTextLen(List<AiMessage> messages) {
    var total = 0;
    for (final message in messages) {
      if (message.role != AiRole.assistant) continue;
      for (final part in message.parts) {
        if (part is AiTextPart) total += part.text.length;
      }
    }
    return total;
  }

  /// Schedules the single expiry check for the watch window.
  ///
  /// This is not a poll: nothing is requested while the watch is live. The
  /// timer only bounds a watch whose agent never reports out-of-turn progress,
  /// so the seat lease cannot be held forever.
  void _scheduleBackgroundExpiry() {
    if (_closing || isClosed || _backgroundSyncTimer != null) return;
    final started = _backgroundSyncStartedAt;
    if (started == null) return;
    final remaining = backgroundSyncWindow - DateTime.now().difference(started);
    if (remaining <= Duration.zero) {
      unawaited(_onBackgroundWatchExpired(started));
      return;
    }
    _backgroundSyncTimer = Timer(remaining, () {
      _backgroundSyncTimer = null;
      unawaited(_onBackgroundWatchExpired(started));
    });
  }

  Future<void> _onBackgroundWatchExpired(DateTime started) async {
    if (_closing || isClosed) {
      _stopBackgroundSync();
      return;
    }
    // One liveness check at the window edge: the agent's own on-disk evidence
    // can settle a watch whose end frame never arrived.
    if (await _backgroundWorkSettled(started)) return;
    if (_closing || isClosed) return;
    _expireBackgroundWatch();
  }

  /// Releases the lease when the liveness probe proves the out-of-turn work is
  /// over. Returns whether the watch was stopped.
  Future<bool> _backgroundWorkSettled(DateTime started) async {
    final probe = _backgroundLiveness;
    if (probe == null || !_backgroundWorkActive) return false;
    final verdict = await probe.probe(since: started);
    if (verdict != AcpBackgroundLiveness.idle) return false;
    if (_closing || isClosed || !_backgroundWorkActive) return false;
    // A child tracked from protocol frames outranks the disk probe.
    if (_liveSubagents.isNotEmpty) return false;
    _stopBackgroundSync();
    return true;
  }

  /// The agent finished a run it started on its own — the follow-up it drains
  /// for a finished background task. That run is modelled as an in-flight turn
  /// ([_beginResumedTurn]), so this ends it.
  ///
  /// The same frame also ends a run the client cancelled, so it only settles a
  /// watch whose resumed run the watch has actually seen. A run that produced
  /// no live output gets one reconcile first.
  Future<void> _onOutOfTurnStop() async {
    if (!_backgroundWorkActive) return;
    if (!_resumedRunActive) {
      if (state.inTurn) {
        // A client turn owns the seat; this frame ended the resumed run behind
        // it, so only the background watch is over.
        _stopBackgroundSync();
        return;
      }
      await syncHistory();
      if (_closing || isClosed || !_backgroundWorkActive) return;
      if (!_resumedRunActive) return;
    }
    _stopBackgroundSync();
    await _endTurn(skipCheckpoint: true);
    // The resumed run's final answer usually lands after the last output the
    // UI saw; reconcile once so it shows without waiting for a reopen.
    await syncHistory();
  }

  /// Releases the seat lease when the watch window closes.
  ///
  /// A resumed turn has no client prompt and no guaranteed end frame for every
  /// CLI, so the window is its last bound: leaving `inTurn` set would pin the
  /// working indicator (and queue every follow-up) forever.
  void _expireBackgroundWatch() {
    final resumedTurn = _resumedRunActive && state.inTurn;
    _stopBackgroundSync();
    if (resumedTurn && !_closing && !isClosed) {
      unawaited(_endTurn(skipCheckpoint: true));
    }
  }

  void _stopBackgroundSync() {
    _backgroundSyncTimer?.cancel();
    _backgroundSyncTimer = null;
    _backgroundSyncStartedAt = null;
    _resumedRunActive = false;
    if (!_backgroundWorkActive) return;
    _backgroundWorkActive = false;
    _backgroundBaselineTextLen = null;
    _backgroundKnownBgIds.clear();
    _seatLeases?.releaseBackgroundTask(
      sessionId: sessionId,
      memberId: seatMemberId,
      leaseId: backgroundLeaseId,
    );
  }

  /// Merges a full replay into [current] by locating the last live message.
  ///
  /// Appends only the replayed messages after that anchor; a matched anchor is
  /// replaced with the replayed parts so a truncated final message gains the
  /// text the app missed, while its local id/createdAt are preserved.
  ///
  /// A replay without that anchor is a shrunk agent-side view (auto-compaction,
  /// fork), not a correction of the transcript: the app transcript is the UI
  /// source of truth, so local rows survive and the replay only adds messages
  /// the transcript does not already show.
  List<AiMessage> _mergeReplayedHistory({
    required List<AiMessage> current,
    required List<AiMessage> replayed,
  }) {
    if (replayed.isEmpty || current.isEmpty) {
      return current.isEmpty ? replayed : current;
    }
    var lastIdx = -1;
    for (var i = current.length - 1; i >= 0; i--) {
      if (current[i].role != AiRole.system) {
        lastIdx = i;
        break;
      }
    }
    if (lastIdx < 0) return [...current, ...replayed];
    final anchor = current[lastIdx];
    var match = -1;
    for (var i = replayed.length - 1; i >= 0; i--) {
      if (_messagesMatch(anchor, replayed[i])) {
        match = i;
        break;
      }
    }
    if (match < 0) {
      // The replay does not contain the local tail. A compacted / forked agent
      // history replays a shorter view, never a correction of the transcript:
      // keep every local row and append only replayed content the transcript
      // does not already show.
      final additions = <AiMessage>[
        for (final message in replayed)
          if (!current.any((local) => _messagesOverlap(local, message)))
            message,
      ];
      if (additions.isEmpty) return current;
      return [...current, ...additions];
    }
    final replacement = _mergeMatchedMessage(anchor, replayed[match]);
    return [
      ...current.sublist(0, lastIdx),
      replacement,
      ...replayed.sublist(match + 1),
      ...current.sublist(lastIdx + 1),
    ];
  }

  /// Symmetric counterpart of [_messagesMatch], used when a replay has no
  /// local anchor so replayed content the transcript already shows is not
  /// appended twice.
  bool _messagesOverlap(AiMessage a, AiMessage b) {
    if (a.role != b.role) return false;
    final aText = _textOf(a);
    final bText = _textOf(b);
    if (a.role != AiRole.assistant) return aText == bText;
    // A compacted replay is a *truncated view* of the local turn: it carries
    // the post-compaction continuation, which the live message already holds
    // as a suffix (the local message spans the whole turn, the replay restarts
    // at the compaction boundary). Prefix-only matching misses that, so the
    // continuation is appended a second time. Containment also catches the
    // ordinary "replay extends the local message" case.
    if (aText.isNotEmpty && bText.isNotEmpty) {
      return aText.contains(bText) || bText.contains(aText);
    }
    final aTools = _toolIdsOf(a);
    final bTools = _toolIdsOf(b);
    if (aTools.isNotEmpty || bTools.isNotEmpty) {
      return aTools.length == bTools.length && aTools.containsAll(bTools);
    }
    final aReasoning = _reasoningOf(a);
    final bReasoning = _reasoningOf(b);
    return aReasoning.contains(bReasoning) ||
        bReasoning.contains(aReasoning);
  }

  bool _messagesMatch(AiMessage current, AiMessage replayed) {
    if (current.role != replayed.role) return false;
    final currentText = _textOf(current);
    final replayedText = _textOf(replayed);
    switch (current.role) {
      case AiRole.user:
        return currentText == replayedText;
      case AiRole.assistant:
        if (currentText.isNotEmpty) {
          return replayedText.startsWith(currentText);
        }
        final currentTools = _toolIdsOf(current);
        final replayedTools = _toolIdsOf(replayed);
        if (currentTools.isNotEmpty) {
          return currentTools.every(replayedTools.contains);
        }
        final currentReasoning = _reasoningOf(current);
        if (currentReasoning.isNotEmpty) {
          return _reasoningOf(replayed).startsWith(currentReasoning);
        }
        return replayedTools.isEmpty && _reasoningOf(replayed).isEmpty;
      case AiRole.system:
        return false;
    }
  }

  AiMessage _mergeMatchedMessage(AiMessage current, AiMessage replayed) {
    // The replay is the authoritative agent-side view, but a live message can
    // carry the same prose split into several streamed text parts. Compare
    // content length and tool count instead of part count so the split is not
    // mistaken for missing content.
    final currentContent =
        _textOf(current).length + _reasoningOf(current).length;
    final replayedContent =
        _textOf(replayed).length + _reasoningOf(replayed).length;
    if (replayedContent < currentContent) return current;
    final currentTools = _toolIdsOf(current).length;
    final replayedTools = _toolIdsOf(replayed).length;
    if (replayedContent == currentContent && replayedTools <= currentTools) {
      // Same content; keep the local instance (and its streamed text split).
      return current;
    }
    if (_messageShapeEqual([replayed], [current])) return current;
    return current.copyWith(parts: replayed.parts);
  }

  String _textOf(AiMessage message) => [
    for (final part in message.parts)
      if (part is AiTextPart) part.text,
  ].join();

  String _reasoningOf(AiMessage message) => [
    for (final part in message.parts)
      if (part is AiReasoningPart) part.text,
  ].join();

  Set<String> _toolIdsOf(AiMessage message) => {
    for (final part in message.parts)
      if (part is AiToolCallPart) part.toolCallId,
  };

  bool _messageShapeEqual(List<AiMessage> a, List<AiMessage> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
      if (a[i].parts.length != b[i].parts.length) return false;
      for (var j = 0; j < a[i].parts.length; j++) {
        if (_partShape(a[i].parts[j]) != _partShape(b[i].parts[j])) {
          return false;
        }
      }
    }
    return true;
  }

  String _partShape(AiMessagePart part) => switch (part) {
    AiTextPart(:final text) => 'text:${text.hashCode}',
    AiReasoningPart(:final text) => 'reason:${text.hashCode}',
    AiCompactionPart(
      :final compactionId,
      :final status,
      :final summary,
      :final error,
    ) =>
      'compaction:$compactionId:${status.name}:${summary.hashCode}:'
          '${error?.hashCode}',
    AiToolCallPart(
      :final toolCallId,
      :final toolName,
      :final status,
      :final isError,
    ) =>
      'tool:$toolCallId:$toolName:${status.name}:$isError',
  };

  void _onPermissionRequest(AgentPermissionRequest request) {
    _onClientRequest(AcpPendingPermission(request));
  }

  void _onClientRequest(AcpPendingClientRequest pending) {
    if (_closing || isClosed || state.phase == AcpChatPhase.ended) return;
    emit(state.copyWith(pendingClient: pending));
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.waiting));
  }

  // ----- helpers -----

  AiMessage _userMessage(String text, {String? id}) => AiMessage(
    id: id ?? 'acp-u-${_uuid.v4()}',
    role: AiRole.user,
    parts: [AiTextPart(text: text)],
    createdAt: DateTime.now(),
  );

  /// Appends parts onto the tip assistant message (streaming continuation),
  /// or opens a new assistant message when the tip is not appendable.
  ///
  /// Thought and text are two channels punctuated by tool calls: a chunk
  /// concatenates onto the last same-kind part in the current segment.
  /// Interleaved token streams therefore stay one reasoning part and one
  /// text part, instead of one thinking-process step per switch.
  ///
  /// Always re-emits the derived turn activity: a chunk that carries no
  /// visible text is dropped as an empty stream part but must still move the
  /// status from thinking to generating.
  void _appendMessageParts(List<AiMessagePart> parts) {
    final replaying = _replayMessages != null;
    final incoming = [
      for (final part in parts)
        if (!_isEmptyStreamPart(part)) part,
    ];
    final activity = replaying ? AcpChatActivity.none : _turnActivity();
    if (incoming.isEmpty) {
      if (replaying || activity == state.activity) return;
      emit(state.copyWith(activity: activity));
      return;
    }
    final messages = [...(_replayMessages ?? state.messages)];
    if (messages.isNotEmpty && messages.last.role == AiRole.assistant) {
      final tip = messages.last;
      messages[messages.length - 1] = tip.copyWith(
        parts: _coalesceStreamingParts(tip.parts, incoming),
      );
    } else {
      messages.add(
        AiMessage(
          id: 'acp-a-${_uuid.v4()}',
          role: AiRole.assistant,
          parts: _coalesceStreamingParts(const [], incoming),
          createdAt: DateTime.now(),
        ),
      );
    }
    final tipIndex = messages.length - 1;
    final tip = messages[tipIndex];
    if (tip.role == AiRole.assistant) {
      messages[tipIndex] = tip.copyWith(parts: _splitStreamingText(tip.parts));
    }
    if (replaying) {
      _replayMessages = messages;
      return;
    }
    emit(state.copyWith(messages: messages, activity: activity));
  }

  /// Merges a replayed `user_message_chunk` into the replay buffer.
  ///
  /// Unlike live chunks, replay chunks carry both roles; a user chunk opens (or
  /// continues) a user message so the assistant chunks that follow do not get
  /// appended onto the previous assistant bubble.
  void _appendReplayUserChunk(String text) {
    final messages = _replayMessages;
    if (messages == null || text.isEmpty) return;
    if (messages.isNotEmpty && messages.last.role == AiRole.user) {
      final tip = messages.last;
      messages[messages.length - 1] = tip.copyWith(
        parts: _coalesceStreamingParts(tip.parts, [AiTextPart(text: text)]),
      );
      return;
    }
    messages.add(_userMessage(text));
  }

  static bool _isEmptyStreamPart(AiMessagePart part) => switch (part) {
    AiTextPart(:final text) => text.isEmpty,
    AiReasoningPart(:final text) => text.isEmpty,
    _ => false,
  };

  static List<AiMessagePart> _coalesceStreamingParts(
    List<AiMessagePart> existing,
    List<AiMessagePart> incoming,
  ) {
    final out = [...existing];
    for (final part in incoming) {
      appendAcpStreamChannelPart(out, part);
    }
    return out;
  }

  /// Character budget for one live assistant text part.
  ///
  /// Completed paragraphs move into their own [AiTextPart]. [AiMessageParts]
  /// caches rendered nodes by part instance (and markdown compiles by text), so
  /// only the tail part is re-parsed on each streamed update instead of the
  /// whole message. ~8 KB keeps one parse cheap and bounds part churn.
  static const _kStreamingTextSplitChars = 8000;

  /// Splits an oversized live assistant text part at a paragraph boundary.
  ///
  /// Only the last text part is considered, and only when it is plain prose
  /// growth. The split keeps `parts.map((p) => p.text).join()` identical, so
  /// replay matching and copy/export semantics do not change. Fenced code
  /// blocks are never split: their blank lines are content, not boundaries.
  static List<AiMessagePart> _splitStreamingText(List<AiMessagePart> parts) {
    if (parts.isEmpty) return parts;
    final last = parts.last;
    if (last is! AiTextPart || last.text.length <= _kStreamingTextSplitChars) {
      return parts;
    }
    final split = _streamingTextSplitIndex(last.text);
    if (split <= 0 || split >= last.text.length) return parts;
    return [
      ...parts.sublist(0, parts.length - 1),
      AiTextPart(text: last.text.substring(0, split)),
      AiTextPart(text: last.text.substring(split)),
    ];
  }

  /// Index just after the paragraph boundary to split at, or -1.
  ///
  /// Prefers the last blank line inside the budget (but past half of it, so a
  /// tiny head does not create a still-oversized tail), then the first blank
  /// line after the budget. Returns -1 when the only boundaries are too early
  /// or all blank lines live inside a fenced block — a giant single block is
  /// cheaper to parse once than to render as broken fragments.
  static int _streamingTextSplitIndex(String text) {
    const limit = _kStreamingTextSplitChars;
    // Bound the scan: once a part has no usable boundary in the first two
    // budgets (e.g. one huge fenced block), keep it whole instead of walking
    // a multi-MB string on every update.
    final scanEnd = text.length < limit * 2 ? text.length : limit * 2;
    var inFence = false;
    var lineStart = 0;
    int? lastBefore;
    int? firstAfter;
    for (var i = 0; i < scanEnd; i++) {
      if (text.codeUnitAt(i) != 0x0A) continue; // '\n'
      final line = text.substring(lineStart, i);
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        inFence = !inFence;
      } else if (!inFence && line.trim().isEmpty) {
        final end = i + 1;
        if (end <= limit) {
          lastBefore = end;
        } else {
          firstAfter ??= end;
          break;
        }
      }
      lineStart = i + 1;
    }
    if (lastBefore != null && lastBefore >= limit ~/ 2) {
      return lastBefore;
    }
    return firstAfter ?? -1;
  }

  void _applyAttention(AgentStatusEvent event) {
    _attention?.applyEvent(
      sessionId: sessionId,
      memberId: seatMemberId,
      event: event.copyWith(cli: tool),
      skipPermissions: false,
    );
  }

  bool _isAuthNoticeMessage(AiMessage message) {
    final text = _strings?.notLoggedIn ?? defaultAcpChatStrings.notLoggedIn;
    return message.role == AiRole.system &&
        message.parts.any((p) => p is AiTextPart && p.text == text);
  }

  /// Drops the handshake "not logged in" row once the agent is actually
  /// authenticated or has started streaming (the CLI probe can report `none`
  /// while session OAuth in CLAUDE_CONFIG_DIR still works).
  void _removeAuthNoticeMessage() {
    if (!state.messages.any(_isAuthNoticeMessage)) return;
    emit(
      state.copyWith(
        messages: [
          for (final message in state.messages)
            if (!_isAuthNoticeMessage(message)) message,
        ],
      ),
    );
  }

  /// Appends a standalone system message (turn errors, lifecycle notices).
  void _appendSystemMessage(String text) {
    emit(
      state.copyWith(
        messages: [
          ...state.messages,
          AiMessage(
            id: 'acp-sys-${_uuid.v4()}',
            role: AiRole.system,
            parts: [AiTextPart(text: text)],
            createdAt: DateTime.now(),
          ),
        ],
      ),
    );
  }

  List<AiMessage> _messagesForDisk() {
    final error = state.error;
    if (error == null || error.kind != AcpChatErrorKind.processExited) {
      return state.messages;
    }
    return [
      for (final message in state.messages)
        if (!(message.role == AiRole.system &&
            message.parts.whereType<AiTextPart>().map((p) => p.text).join() ==
                error.message))
          message,
    ];
  }

  Future<void> _persist() async {
    // A queued text run is part of the snapshot: never write a transcript that
    // is missing the last few tokens of the turn.
    _flushPendingStreamRuns();
    if (!_allowPersist) return;
    final transcript = _transcript;
    if (transcript == null) return;
    final snapshot = _messagesForDisk();
    // Publish before waiting for disk: transcript compaction / slow media must
    // not freeze the live remote stream. The final invalidation/snapshot reload
    // reconciles if the write fails.
    _queueStreamSnapshot(snapshot);
    final sw = Stopwatch()..start();
    try {
      await transcript.saveMessages(snapshot);
      final elapsed = sw.elapsedMilliseconds;
      if (elapsed >= 250) {
        appLogger.w(
          '[acp-chat] slow persist session=$sessionId '
          'messages=${snapshot.length} ms=$elapsed',
        );
      }
    } on Object catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] persist failed session=$sessionId: $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _queueStreamSnapshot(List<AiMessage> snapshot) {
    _pendingStreamSnapshot = snapshot;
    _streamPublishTimer ??= Timer(chunkCoalesceWindow, _flushStreamSnapshot);
  }

  void _flushStreamSnapshot({bool cancelTimer = false}) {
    if (cancelTimer) _streamPublishTimer?.cancel();
    _streamPublishTimer = null;
    final snapshot = _pendingStreamSnapshot;
    _pendingStreamSnapshot = null;
    if (snapshot == null || isClosed) return;
    final sw = Stopwatch()..start();
    final delta = buildAcpChatTranscriptDelta(
      previous: _lastStreamedMessages,
      next: snapshot,
      fullParts: true,
    );
    _lastStreamedMessages = snapshot;
    if (delta == null) {
      // Reordering or part removal cannot be expressed as a keyed delta; send
      // a compact snapshot and let the receiver replace its list.
      var payload = encodeAcpChatTranscript(snapshot);
      if (payload.trim().isEmpty) {
        payload = '{"v":2,"type":"reset"}\n';
      }
      SessionContentStreamBus.publish(
        sessionId: sessionId,
        memberId: seatMemberId == acpMemberId ? '' : seatMemberId,
        payload: payload,
        replace: true,
      );
      _logStreamPublish(payload, sw, snapshot.length);
      return;
    }
    if (delta.isEmpty) return;
    final payload = '${delta.map(jsonEncode).join('\n')}\n';
    SessionContentStreamBus.publish(
      sessionId: sessionId,
      memberId: seatMemberId == acpMemberId ? '' : seatMemberId,
      payload: payload,
    );
    _logStreamPublish(payload, sw, snapshot.length);
  }

  void _logStreamPublish(String payload, Stopwatch sw, int messageCount) {
    final now = DateTime.now();
    final gapMs = _lastStreamPublishAt == null
        ? 0
        : now.difference(_lastStreamPublishAt!).inMilliseconds;
    _lastStreamPublishAt = now;
    final elapsed = sw.elapsedMilliseconds;
    if (gapMs < 1000 && payload.length < 4096 && elapsed < 50) return;
    appLogger.d(
      '[acp-stream] flush session=$sessionId bytes=${payload.length} '
      'ms=$elapsed gapMs=$gapMs messages=$messageCount',
    );
  }

  void _scheduleContentInvalidation() {
    _contentInvalidationTimer ??= Timer(const Duration(milliseconds: 200), () {
      _contentInvalidationTimer = null;
      if (isClosed) return;
      SessionContentInvalidationBus.publish(
        sessionId: sessionId,
        memberId: seatMemberId,
      );
    });
  }

  /// Re-mints a lease and retries the launch exactly once. `authRequired`
  /// from `session/new` is a recoverable credential problem, not a dead
  /// session — only a rejected refresh token ends the session.
  ///
  /// The retry re-runs `AcpSessionRuntime.start`, which repeats the launch
  /// (including `authenticate`) from scratch; it never loops, because a second
  /// `auth_required` is classified as [needsLogin] and ends the session.
  Future<_AuthRecoveryOutcome> _recoverAuth({
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    required Map<String, String> baseEnv,
    required List<acpd.McpServer> mcpServers,
    required LaunchSecurityPolicy permissionPolicy,
    required String? resumeSessionId,
    required List<String> additionalDirectories,
  }) async {
    final recovery = authRecovery;
    if (recovery == null) return _AuthRecoveryOutcome.needsLogin;
    final bool ok;
    try {
      ok = await recovery(sessionId).timeout(const Duration(seconds: 20));
    } on TimeoutException catch (error, stackTrace) {
      // A hung IdP / recovery must not leave the seat stuck in launching
      // forever; classify as a sign-in problem so the session ends cleanly.
      appLogger.w(
        '[acp-chat] session $sessionId auth recovery timed out',
        error: error,
        stackTrace: stackTrace,
      );
      return _AuthRecoveryOutcome.needsLogin;
    } on Object catch (error, stackTrace) {
      // CredentialUnavailableException lands here too: a lease that cannot be
      // minted is a sign-in problem, not a launch problem.
      appLogger.e(
        '[acp-chat] session $sessionId auth recovery failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return _AuthRecoveryOutcome.needsLogin;
    }
    if (!ok) return _AuthRecoveryOutcome.needsLogin;
    if (_closing || isClosed) return _AuthRecoveryOutcome.needsLogin;
    try {
      await _runtime.start(
        tool: tool,
        executable: executable,
        sessionToolDir: sessionToolDir,
        workingDirectory: workingDirectory,
        baseEnv: baseEnv,
        mcpServers: mcpServers,
        permissionPolicy: permissionPolicy,
        resumeSessionId: resumeSessionId,
        additionalDirectories: additionalDirectories,
      );
      return _AuthRecoveryOutcome.recovered;
    } on acpd.RpcError catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] session $sessionId auth recovery launch failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return error.code == acpd.ErrorCode.authRequired.code
          ? _AuthRecoveryOutcome.needsLogin
          : _AuthRecoveryOutcome.launchFailure;
    } on TimeoutException catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] session $sessionId auth recovery launch timed out: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return _AuthRecoveryOutcome.needsLogin;
    } on Object catch (error, stackTrace) {
      appLogger.e(
        '[acp-chat] session $sessionId auth recovery launch failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      return _AuthRecoveryOutcome.launchFailure;
    }
  }

  void _endWith(AcpChatErrorKind kind, String message) {
    if (_closing || isClosed) return;
    _flushPendingStreamRuns();
    _disarmCancelSettle();
    _stopBackgroundSync();
    _queuedPrompt = null;
    _resetTurnTrackers();
    _appendSystemMessage(message);
    emit(
      state.copyWith(
        phase: AcpChatPhase.ended,
        inTurn: false,
        pendingClient: null,
        error: AcpChatError(kind: kind, message: message),
        activity: AcpChatActivity.none,
        modelState: null,
      ),
    );
    _applyAttention(const AgentStatusEvent(state: AgentSeatAttention.done));
    if (kind != AcpChatErrorKind.processExited) {
      unawaited(_persist());
    }
  }
}

/// One contiguous run of streamed text or reasoning held for coalescing.
class _PendingStreamRun {
  _PendingStreamRun({required this.isThought});

  final bool isThought;
  final StringBuffer text = StringBuffer();
}
