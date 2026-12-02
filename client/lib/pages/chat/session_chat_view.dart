import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:tp_markdown/tp_markdown.dart';

import '../../cubits/ai_history_cubit.dart';
import '../../cubits/agent_attention_cubit.dart';
import '../../cubits/chat_cubit.dart';
import '../../cubits/session/acp/acp_chat_runtime_cubit.dart';
import '../../cubits/cli_presets_cubit.dart';
import '../../cubits/layout_cubit.dart';
import '../../cubits/launch_profile_cubit.dart';
import '../../cubits/member_presence_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../models/failed_message_record.dart';
import '../../models/member_presence.dart';
import '../../models/workspace.dart';
import '../../models/workspace_launch_context.dart';
import '../../repositories/workspace_project_config_repository.dart';
import '../../services/cli/preset_resolver.dart';
import '../../services/commands/key_chord.dart';
import '../../services/commands/shortcut_focus.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../services/chat/session/session_member_cli_resolver.dart';
import '../../services/cli/tasks/cli_task_board_controller.dart';
import '../../services/chat/conversation/compose/compose_clip.dart';
import '../../services/chat/conversation/compose/compose_draft.dart';
import '../../services/chat/conversation/compose/compose_draft_cache.dart';
import '../../services/chat/conversation/compose/compose_text_controller.dart';
import '../../services/chat/conversation/compose/compose_file_attach.dart';
import '../../services/file_selection/show_local_file_selection.dart';
import 'acp_seat_message_sync.dart';
import 'session_chat_voice_controller.dart';
import '../../services/chat/conversation/follow_up/follow_up_queue.dart';
import '../../services/chat/conversation/history/acp_seat_transcript_reader.dart';
import '../../services/ssh/ssh_connection_gate.dart';
import '../../services/chat/conversation/history/ai_history_live_refresh_controller.dart';
import '../../services/chat/conversation/history/failed_message_store.dart';
import '../../services/chat/conversation/history/chat_transcript_find_controller.dart';
import '../../services/acp/acp_chat_transcript_replay.dart';
import '../../services/acp/acp_tool_bubble.dart';
import '../../services/chat/conversation/history/history_seat_key.dart';
import '../../services/session_sync/session_content_invalidation_bus.dart';
import '../../services/session_sync/session_content_stream_bus.dart';
import '../../widgets/remote_activity_builder.dart';
import '../../services/chat/send/send_channels.dart';
import '../../services/chat/send/send_ports.dart';
import '../../services/chat/send/send_transaction.dart';
import '../../services/chat/send/send_transcript_probe.dart';
import '../../services/chat/session/chat_tab.dart';
import 'ai_message_strings_from_l10n.dart';
import '../../services/chat/conversation/history/history_hydration_scope.dart';
import '../../services/chat/conversation/history/history_awaiting_working_sync.dart';
import 'pinned_session_history_column_width.dart';
import '../../widgets/home_storage_scope.dart';
import '../../services/chat/runtime/pty/pending_user_message.dart';
import '../../utils/debug/debug_bloc_rebuild.dart';
import '../../utils/logging/logger.dart';
import '../../utils/session/session_chat_identity.dart';
import 'launch_error_card_retry.dart';
import 'session_chat_compose_section.dart';
import 'session_seat_working.dart';
import 'acp_runtime_scope.dart';
import 'session_chat_message_area.dart';
import 'agent_permission_attention_banner.dart';
import 'chat_find_bar.dart';
import 'chat_message_locator.dart';
import 'chat_outline.dart';
import 'chat_reveal_controller.dart';
import 'chat_user_message_jump_dialog.dart';
import 'session_follow_up_compose_submit.dart';
import 'history_continue_delivery.dart';
import '../home_workspace/workspace/workspace_session_actions.dart';
import 'operator_history_send.dart';
import 'session_history_review_submit.dart';
import 'subagent_preview_controller.dart';

/// Fired by Mod+F (Ctrl+F / Cmd+F) in [SessionChatView] to toggle the find
/// bar. Escape is handled inside [ChatFindBar], which is only mounted while
/// find is visible.
class _ChatFindToggleIntent extends Intent {
  const _ChatFindToggleIntent();
}

/// Bound Chat view: history thread + slim compose for a session body.
/// Outcome of one history-load attempt.
///
/// [deferred] means the seat is cold/offstage and must not touch disk yet;
/// [pty] loaded a CLI transcript; [acp] republished the app-owned transcript.
enum _HistoryLoadOutcome { deferred, pty, acp }

class SessionChatView extends StatefulWidget {
  const SessionChatView({
    required this.session,
    required this.workspace,
    required this.selectedMemberId,
    required this.onSubmit,
    this.team,
    this.launchError,
    this.onRemapDeadTarget,
    this.onRetry,
    this.sessionConnectInProgress = false,
    this.isSubmitting = false,
    this.isMailboxUnread,
    this.peekContinueChannel,
    this.routeActive = true,
    this.projectConfigRepository,
    this.failedMessageStore,
    this.acpRuntime,
    this.viewToggle,
    super.key,
  });

  final AppSession session;
  final Workspace workspace;
  final String selectedMemberId;
  final TeamProfile? team;

  /// Connect+deliver outcome so compose can clear and latch mailbox Queued rows.
  final Future<HistoryContinueSubmitResult> Function(String message) onSubmit;
  final String? launchError;
  final VoidCallback? onRemapDeadTarget;
  final VoidCallback? onRetry;
  final bool sessionConnectInProgress;
  final bool isSubmitting;

  /// When non-null, mailbox Queued rows poll this until the member consumes mail.
  final bool Function(String mailId)? isMailboxUnread;

  /// Optional pre-submit channel peek so mailbox continues skip optimistic
  /// thread pending (confirmed again after connect inside [onSubmit]).
  final HistoryContinueChannel Function()? peekContinueChannel;

  /// When false and the seat member is not running, live transcript refresh stops
  /// (warm keep-alive). Task 7 plumbs this from the workspace route scope.
  final bool routeActive;

  /// Injectable for tests; defaults to the app storage-backed repository.
  final WorkspaceProjectConfigRepository? projectConfigRepository;

  /// Injectable persisted delivery state for restart-safe optimistic bubbles.
  final FailedMessageStore? failedMessageStore;

  /// Terminal-less ACP runtime (gemini phase 1) driving this view's history
  /// seat; null for regular PTY-backed sessions.
  final AcpChatRuntimeCubit? acpRuntime;

  /// Icon-only Chat/Terminal control docked into the top-right task-board
  /// capsule. The host passes the bare [SessionWorkbenchViewIcons]; standalone
  /// chrome lives in [SessionWorkbenchViewToggle] for non-chat surfaces.
  /// Null for chat-only seats (ACP): they have no terminal view to toggle to,
  /// but still get the task capsule when the transcript carries tasks.
  final Widget? viewToggle;

  @override
  State<SessionChatView> createState() => _SessionChatViewState();
}

class _SessionChatViewState extends State<SessionChatView> {
  final _controller = ComposeTextController();
  final _clip = ComposeClip();
  late final FocusNode _focusNode;
  late final SessionVoiceController _voice;
  final _subagentPreview = SubagentPreviewController();
  AiHistoryLiveRefreshController? _liveRefresh;

  /// 创建 [_liveRefresh] 时的 seat 作用域标识;作用域未变时复用 controller,
  /// 避免 working 状态翻转 / load 完成回调反复"停旧建新"。
  String? _liveRefreshScope;

  /// [_startLiveRefresh] 的在途启动链:并发调用合并为一条,见 [_startLiveRefresh]。
  Future<void>? _liveRefreshStartInFlight;

  /// Single-flight for the non-forced history load: mount, activation, and
  /// running/busy transitions can fire in one async window; coalesce so a cold
  /// seat is never parsed twice.
  Future<_HistoryLoadOutcome>? _historyLoadInFlight;
  AiHistorySeat? _seat;
  CliTaskBoardController? _taskBoardController;

  /// Journal recovery runs once per bound seat, after its first completed load.
  var _sendRecoveryDone = false;
  var _sendRecoveryInFlight = false;

  final _submitLock = HistoryContinueSubmitLock();
  final _mailboxQueued = StreamController<PendingUserMessage>.broadcast();
  late final StreamSubscription<OperatorMailboxQueuedEvent> _operatorMailboxSub;

  /// Streams [AcpChatRuntimeCubit] state into the history seat (ACP sessions).
  StreamSubscription<AcpChatRuntimeState>? _acpRuntimeSub;

  /// Seat key whose app-owned ACP transcript snapshot was already read. Guards
  /// against re-reading the file on every refresh/rebuild for an unattached
  /// runtime (history-only open, reclaimed runtime).
  String? _acpSnapshotSeatKey;
  Timer? _acpSnapshotPoll;

  /// At most one transcript read in flight. A burst of content invalidation /
  /// poll ticks coalesces onto it instead of each re-reading the whole
  /// transcript over SFTP (which hammered the storage plane into retiring).
  Future<void>? _acpSnapshotReadInFlight;
  bool _acpSnapshotRerunRequested = false;
  StreamSubscription<SessionContentInvalidation>? _contentInvalidationSub;
  StreamSubscription<SessionContentStreamChunk>? _contentStreamSub;
  DateTime? _lastContentStreamAt;

  /// True from optimistic enqueue through connect/boot/inject settle so idle
  /// grace cannot blank tip chrome while History continue is still in flight.
  var _historyContinueInFlight = false;

  /// Bumped whenever submit discards the compose draft so a late
  /// [_hydrateComposeDraft] cannot seed text the user already sent.
  var _composeDraftSeedGeneration = 0;
  var _suppressComposeDraftPersistence = false;

  /// mailId → seat key at queue time (guards wrong-seat timeline refresh).
  final Map<String, String> _mailboxQueuedSeats = {};
  var _mailboxQueuedClearToken = 0;
  final _submitBusy = ValueNotifier(false);

  /// Hides compose Stop immediately; PTY idleAfter can stay "working" after Ctrl+C.
  final _userStoppedTurn = ValueNotifier(false);

  /// Workspace-layer bundle (project-config.json) so the review compose slash
  /// menu shows the same skills/plugins/MCP as the landing compose.
  ConfigBundle _workspaceBundle = const ConfigBundle();
  int _workspaceBundleGeneration = 0;
  late final WorkspaceProjectConfigRepository _projectConfigRepository;
  late final FailedMessageStore _failedMessageStore;
  FailedMessageRecord? _editingFailedMessage;
  final Set<String> _retryingFailedMessageIds = <String>{};

  /// Host-owned Timer for [historyAwaitingIdleGrace]; latch lives on the seat.
  Timer? _awaitingIdleGraceTimer;

  /// Chat find bar (Mod+F): full-transcript search + n/N navigation, revealed
  /// via [AiHistorySeat.revealMessage] + [ChatRevealController].
  final _findQueryController = TextEditingController();
  final _findFocusNode = FocusNode(debugLabel: 'session_chat_find');
  // late: the provider closure reads `_seat`, which is bound after construction.
  late final _findController = ChatTranscriptFindController(
    messagesProvider: () => _seat?.loadedMessages ?? const [],
  );
  final _revealController = ChatRevealController();
  final _visibleOwnerId = ValueNotifier<String?>(null);
  final _emptyRuntime = ExternalStoreAiThreadRuntime();
  late final ChatMessageLocator _locator;
  bool _findVisible = false;
  String? _locateHighlightId;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: 'session_history_review_compose');
    _voice = SessionVoiceController(composeController: _controller);
    // Restore the cached session draft before attaching the change listener so
    // the restore does not notify _onComposeChanged (no setState during mount).
    final draft = composeDraftCache.sessionDraft(widget.session.sessionId);
    if (draft != null && draft.isNotEmpty) {
      _controller.value = TextEditingValue(
        text: draft.text,
        selection: TextSelection.collapsed(offset: draft.text.length),
      );
      _controller.restoreDocument(draft.tokens);
    }
    _controller.addListener(_onComposeChanged);
    unawaited(_hydrateComposeDraft());
    _projectConfigRepository =
        widget.projectConfigRepository ??
        // Bare widget tests may construct this view without a repository;
        // homeStorageOf falls back to the native default there.
        WorkspaceProjectConfigRepository(storage: homeStorageOf(context));
    final homeStorage = homeStorageOf(context);
    _failedMessageStore =
        widget.failedMessageStore ??
        FailedMessageStore(
          fs: homeStorage.fs,
          rootPath: homeStorage.appDataRoot,
          locks: homeStorage.locks.pool('failed-messages'),
        );
    _locator = ChatMessageLocator(
      loadedMessages: () => _seat?.loadedMessages ?? const [],
      runtime: () => _seat?.runtime ?? _emptyRuntime,
      revealInWindow: (index) {
        _seat?.revealMessage(index);
      },
      revealController: _revealController,
      onHighlight: (id) {
        if (mounted) setState(() => _locateHighlightId = id);
      },
      waitFrame: () {
        final done = Completer<void>();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!done.isCompleted) done.complete();
        });
        return done.future;
      },
    );
    _bindSeat();
    _operatorMailboxSub = context
        .read<ChatCubit>()
        .operatorMailboxQueued
        .listen((event) {
          if (!mounted ||
              event.sessionId != widget.session.sessionId ||
              event.memberId != _shellMemberId) {
            return;
          }
          _mailboxQueuedSeats[event.mailId] = _mailboxSeatKey();
          _mailboxQueued.add(
            PendingUserMessage(id: event.mailId, content: event.text),
          );
        });
    unawaited(_loadHistoryThenHydratePersistedPendingUsers());
    _bindAcpRuntime();
    _syncAcpSnapshotPoll();
    _contentInvalidationSub = SessionContentInvalidationBus.stream.listen((
      event,
    ) {
      if (!mounted || event.sessionId != widget.session.sessionId) return;
      if (!_usesAcpTranscript || widget.acpRuntime != null) return;
      unawaited(_loadAcpTranscriptSnapshot(force: true));
    });
    _contentStreamSub = SessionContentStreamBus.stream.listen((chunk) {
      if (!mounted || chunk.sessionId != widget.session.sessionId) return;
      if (widget.acpRuntime != null) return;
      final memberId = widget.selectedMemberId.trim();
      if (chunk.memberId.isNotEmpty && chunk.memberId != memberId) return;
      _lastContentStreamAt = DateTime.now();
      if (chunk.replace) {
        // Speculative snapshot: during lazy attach it can predate the just-sent
        // turn, so keep the optimistic bubble until the hydrated publish.
        _seat?.adoptExternalMessages(
          _refineAcpHistorySnapshot(
            decodeAcpChatTranscript(chunk.payload),
            session: widget.session,
          ),
          dropPendings: false,
        );
        return;
      }
      _seat?.applyExternalTranscriptDelta(chunk.payload, dropPendings: false);
    });
    unawaited(_loadWorkspaceProjectBundle());
  }

  /// Terminal-less ACP session (gemini phase 1): the pod history seat's
  /// external-store runtime is driven by the attached [AcpChatRuntimeCubit]
  /// instead of the CLI transcript loader (which has nothing to read for
  /// ACP — the app-side message table is the single source).
  void _bindAcpRuntime() {
    final runtime = widget.acpRuntime;
    if (runtime == null) return;
    // Kept-alive tabs stay mounted behind the active one; republishing the seat
    // on every stream event rebuilds a transcript nobody can see. The
    // routeActive transition re-syncs once on return (_refreshWhenHot).
    if (widget.routeActive) _syncAcpMessages(runtime);
    _acpRuntimeSub = runtime.stream.listen((_) {
      if (!mounted || !widget.routeActive) return;
      _syncAcpMessages(runtime);
    });
  }

  void _syncAcpMessages(AcpChatRuntimeCubit runtime) {
    final seat = _seat;
    if (seat == null || seat.isClosed) return;
    final session = _locateSession;
    seat.bindExternalContext(
      session: session,
      memberId: widget.selectedMemberId,
      launchContext: _launchContextFor(session),
      team: widget.team,
      workingDirectory: _workspaceRootFor(session),
    );
    if (shouldShowAcpHistoryLoading(
      cubitMessages: runtime.state.messages,
      historyHydrated: runtime.state.historyHydrated,
    )) {
      seat.markExternalLoading();
    } else if (shouldPublishAcpSeatMessages(
      cubitMessages: runtime.state.messages,
      phase: runtime.state.phase,
      seatHasMessages: seat.loadedMessages.isNotEmpty,
      historyHydrated: runtime.state.historyHydrated,
    )) {
      // The hydrated ACP runtime is the single authoritative replacement: its
      // ids never match an optimistic pending, so this is the one point that
      // drops the overlay (default dropPendings=true).
      seat.adoptExternalMessages(runtime.state.messages);
    }
    if (seat.state.awaitingAssistant != runtime.state.inTurn) {
      seat.setAwaitingAssistant(runtime.state.inTurn);
    }
    // Hydration is the moment a journal-restored accepted row becomes
    // answerable; recovery keeps its latch open while it is not.
    if (runtime.state.historyHydrated) {
      unawaited(_recoverSendsOnce(context.read<ChatCubit>()));
    }
  }

  /// Cold ACP seat with no attached runtime (history-only open, or a runtime
  /// reclaimed before the app restarted): paint the app-owned transcript
  /// snapshot instead of leaving the seat on the full-pane loading state.
  ///
  /// Opening a session to read its history must never spawn the agent — the
  /// runtime attaches lazily on the first send (see [_deliverComposeMessage]).
  ///
  /// Coalesces concurrent requests (poll tick + content invalidation burst):
  /// while one read is in flight, every further call joins it and asks for a
  /// single trailing re-read, so a delta burst can no longer turn into one full
  /// SFTP transcript read per invalidation.
  Future<void> _loadAcpTranscriptSnapshot({
    AppSession? session,
    bool force = false,
  }) {
    final inFlight = _acpSnapshotReadInFlight;
    if (inFlight != null) {
      _acpSnapshotRerunRequested = true;
      return inFlight;
    }
    final future = _runAcpSnapshotRead(session: session, force: force);
    _acpSnapshotReadInFlight = future;
    return future.whenComplete(() {
      if (!identical(_acpSnapshotReadInFlight, future)) return;
      _acpSnapshotReadInFlight = null;
      if (_acpSnapshotRerunRequested) {
        _acpSnapshotRerunRequested = false;
        if (mounted) {
          unawaited(_loadAcpTranscriptSnapshot(session: session, force: true));
        }
      }
    });
  }

  Future<void> _runAcpSnapshotRead({
    AppSession? session,
    bool force = false,
  }) async {
    final seat = _seat;
    if (seat == null || seat.isClosed) return;
    final source = session ?? widget.session;
    seat.bindExternalContext(
      session: source,
      memberId: widget.selectedMemberId,
      launchContext: _launchContextFor(source),
      team: widget.team,
      workingDirectory: _workspaceRootFor(source),
    );
    final key = historySeatKey(
      sessionId: widget.session.sessionId,
      selectedMemberId: widget.selectedMemberId,
    );
    if (!force && _acpSnapshotSeatKey == key) return;
    _acpSnapshotSeatKey = key;
    // A reclaimed runtime leaves its transcript on the seat; re-reading the
    // file would only replace identical content and drop pendings. A poll must
    // bypass this because the file may have grown after the first snapshot.
    if (!force && seat.loadedMessages.isNotEmpty) return;
    if (!force) seat.markExternalLoading();
    List<AiMessage>? messages;
    try {
      messages = await AcpSeatTranscriptReader(storage: homeStorageOf(context))
          .load(
            session: source,
            memberId: widget.selectedMemberId,
            personal: isAcpChatSession(source),
          );
    } on Object catch (error, stackTrace) {
      if (isSshProfileDown(error)) {
        // The poll will retry after the coordinator brings the gate up; the
        // cached transcript stays on screen meanwhile.
        appLogger.d(
          '[acp-history] transcript snapshot waiting for transport '
          'session=${widget.session.sessionId} '
          'member=${widget.selectedMemberId}',
          error: error,
          stackTrace: stackTrace,
        );
      } else {
        appLogger.w(
          '[acp-history] transcript snapshot read failed '
          'session=${widget.session.sessionId} '
          'member=${widget.selectedMemberId}',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    // The runtime may have attached while the read was in flight — it owns the
    // transcript from then on (and may already have newer live turns).
    if (!mounted || _seat != seat || widget.acpRuntime != null) return;
    final hasContent = seat.loadedMessages.isNotEmpty;
    // On a mobile SSH home the poll reads the transcript remotely: a dropped
    // connection (or a transient empty/missing snapshot) is not "no messages".
    // Publishing an empty snapshot would wipe the thread the user is reading;
    // keep the cached transcript and let the next poll retry. Only a cold,
    // non-forced seat releases its loading state with an empty snapshot.
    if (messages == null || (messages.isEmpty && hasContent)) {
      if (!force && !hasContent) {
        seat.adoptExternalMessages(const <AiMessage>[], dropPendings: false);
      }
      return;
    }
    // File snapshot read: still speculative during lazy attach — do not drop
    // the optimistic bubble before the hydrated runtime publish.
    // History-only open never starts the runtime, so this is the only place
    // the owning agent's mapper can turn stored titles into bubble cards.
    // The file itself stays as the writer left it.
    seat.adoptExternalMessages(
      _refineAcpHistorySnapshot(messages, session: source),
      dropPendings: false,
    );
  }

  /// Maps a stored ACP transcript through the session agent's own
  /// [AcpToolCallMapper]. A missing mapper, or a call that mapper declines,
  /// keeps the stored part.
  List<AiMessage> _refineAcpHistorySnapshot(
    List<AiMessage> messages, {
    required AppSession session,
  }) {
    final execution = AgentCatalogScope.of(context).executionCapabilities;
    final cli = _lockedCli(
      session: session,
      team: _liveTeamFor(session, context.read<LaunchProfileCubit>()),
      presets: context.read<CliPresetsCubit>().state.presets,
    );
    return AcpToolBubbleAdapter.forAgent(
      mapper: execution.capability<AcpToolCallMapper>(cli),
      history: execution.capability<AiHistoryCapability>(cli),
    ).refineMessages(messages);
  }

  Future<void> _loadWorkspaceProjectBundle() async {
    final generation = ++_workspaceBundleGeneration;
    try {
      final config = await _projectConfigRepository.load(
        widget.session.workspaceId,
      );
      if (!mounted || generation != _workspaceBundleGeneration) return;
      setState(() => _workspaceBundle = config.bundle);
    } on Object {
      if (!mounted || generation != _workspaceBundleGeneration) return;
      setState(() => _workspaceBundle = const ConfigBundle());
    }
  }

  void _bindSeat() {
    final chat = context.read<ChatCubit>();
    final store = chat.podRuntime(widget.session.sessionId)?.history;
    _seat = store != null
        ? store.memberSeat(
            sessionId: widget.session.sessionId,
            memberId: widget.selectedMemberId,
          )
        // Fallback until pods own a HistoryStore (bootstrap wiring).
        : context.read<AiHistoryCubit>().ensureSeat(
            sessionId: widget.session.sessionId,
            selectedMemberId: widget.selectedMemberId,
          );
    final seat = _seat;
    _taskBoardController?.dispose();
    _taskBoardController = seat == null
        ? null
        : CliTaskBoardController(
            runtime: seat.runtime,
            loadedMessages: () => seat.loadedMessages,
          );
  }

  @override
  void didUpdateWidget(covariant SessionChatView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.workspaceId != widget.session.workspaceId) {
      unawaited(_loadWorkspaceProjectBundle());
    }
    final seatChanged =
        oldWidget.session.sessionId != widget.session.sessionId ||
        oldWidget.selectedMemberId != widget.selectedMemberId ||
        oldWidget.team?.id != widget.team?.id;
    if (oldWidget.acpRuntime != widget.acpRuntime) {
      // Tab-level ACP runtime instance was replaced — rebind the sync sub.
      unawaited(_acpRuntimeSub?.cancel());
      _acpRuntimeSub = null;
      _bindAcpRuntime();
    }
    if (seatChanged) {
      _userStoppedTurn.value = false;
      _sendRecoveryDone = false;
      _acpSnapshotSeatKey = null;
      _lastContentStreamAt = null;
      _locator.cancel();
      _visibleOwnerId.value = null;
      _locateHighlightId = null;
      unawaited(_stopLiveRefreshForSeatChange());
      _clearMailboxQueuedUi();
      _editingFailedMessage = null;
      _subagentPreview.clear();
      _bindSeat();
      // The single-flight is seat-scoped: if the previous seat's non-forced
      // load is still in flight, the new seat must not tether to it or it
      // would never get its own load until an unrelated hot transition.
      _historyLoadInFlight = null;
      // Defer: load → runtime.setLoading sync-notifies seat listeners
      // while ancestors (e.g. TpDeferredForegroundMount) are still building.
      // Do not clearPendings here: re-entering a seat (tab switch, team prop
      // resolve flicker) before the CLI transcript is locatable would wipe the
      // optimistic first bubble and show sessionHistoryEmpty. Seat.load()
      // already clears pendings when sessionId/memberId actually change.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_loadHistoryThenHydratePersistedPendingUsers());
      });
    } else if (oldWidget.routeActive != widget.routeActive) {
      unawaited(_refreshWhenHot());
    }
    _syncAcpSnapshotPoll();
  }

  /// ACP history-only seats (no attached runtime) live off the shared
  /// app-owned transcript file. Poll it while the route is visible so a remote
  /// desktop's ACP turn lands without a per-commit event hook.
  void _syncAcpSnapshotPoll() {
    final shouldPoll =
        _usesAcpTranscript && widget.acpRuntime == null && widget.routeActive;
    if (!shouldPoll) {
      _acpSnapshotPoll?.cancel();
      _acpSnapshotPoll = null;
      return;
    }
    _acpSnapshotPoll ??= Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted) return;
      // A live content stream is already updating this seat; keep the poll as
      // a fallback that resumes once deltas stop (unsupported host, dropped
      // connection, or a turn that ended without a final patch).
      final lastStream = _lastContentStreamAt;
      if (lastStream != null &&
          DateTime.now().difference(lastStream) < const Duration(seconds: 4)) {
        return;
      }
      unawaited(_loadAcpTranscriptSnapshot(force: true));
    });
  }

  Future<void> _hydratePersistedPendingUsers() async {
    final seat = _seat;
    if (seat == null) return;
    await seat.hydratePendingUsers(
      store: _failedMessageStore,
      workspaceId: widget.session.workspaceId,
      sessionId: widget.session.sessionId,
    );
  }

  /// The CLI snapshot establishes the user-turn baseline used by FIFO
  /// confirmation. Hydrating before it completes lets existing transcript
  /// turns consume restored records as though they were freshly sent.
  Future<void> _loadHistoryThenHydratePersistedPendingUsers() async {
    final seat = _seat;
    if (seat == null) return;
    final scope = HistoryHydrationScope(
      seat: seat,
      sessionId: widget.session.sessionId,
      memberId: widget.selectedMemberId,
    );
    // _loadHistory hydrates the session document before deciding ACP vs PTY.
    final outcome = await _loadHistory();
    if (!mounted ||
        !scope.isCurrent(
          seat: _seat,
          sessionId: widget.session.sessionId,
          memberId: widget.selectedMemberId,
        )) {
      return;
    }
    // A journal row is only ambiguous once its transcript is on screen: a
    // deferred (cold/offstage) seat has not loaded, so it must not be marked
    // interrupted yet.
    if (outcome != _HistoryLoadOutcome.deferred) {
      await _recoverSendsOnce(context.read<ChatCubit>());
      if (!mounted ||
          !scope.isCurrent(
            seat: _seat,
            sessionId: widget.session.sessionId,
            memberId: widget.selectedMemberId,
          )) {
        return;
      }
    }
    // Terminal-less ACP: the cubit owns the app-side message table; the
    // failed-message store is a PTY delivery concern and must not resurrect
    // stale pending bubbles. Deferred seats have not loaded anything yet.
    if (outcome != _HistoryLoadOutcome.pty) return;
    await _hydratePersistedPendingUsers();
  }

  /// Reconciles journal rows whose send pipeline died with the app.
  ///
  /// Runs once per bound seat, after the first load completes so [hasLanded]
  /// can see the transcript. Any in-flight row becomes a retryable failure;
  /// accepted rows whose turn already landed are dropped.
  Future<void> _recoverSendsOnce(ChatCubit chat) async {
    if (_sendRecoveryDone || _sendRecoveryInFlight) return;
    final store = chat.podRuntime(widget.session.sessionId)?.sendStore;
    // No pod yet: leave the latch open so a later load (after the pod is
    // seeded) can still reconcile the journal.
    if (store == null) return;
    // A send created in this process still has its ports registered. Never
    // rebuild from the journal over a live pipeline; journal-restored rows
    // (including an unresolved accepted row) are safe to reconcile again.
    if (chat.liveSendIds(widget.session.sessionId).isNotEmpty) {
      _sendRecoveryDone = true;
      return;
    }
    _sendRecoveryInFlight = true;
    try {
      _sendRecoveryDone = await store.restoreWithRecovery(
        hasLanded: (tx) => _recoverHasLanded(chat, tx),
      );
    } finally {
      _sendRecoveryInFlight = false;
    }
  }

  /// Whether a recovered `accepted` row already landed.
  ///
  /// An ACP runtime that has not hydrated its transcript yet cannot answer:
  /// report null so the row stays accepted and recovery runs again after the
  /// seat hydrates, instead of failing the row and risking a duplicate send.
  Future<bool?> _recoverHasLanded(ChatCubit chat, SendTransaction tx) async {
    final tab = chat.tabStore.getOpenTabBySessionId(widget.session.sessionId);
    final runtime = tab == null
        ? null
        : acpRuntimeForView(
            session: widget.session,
            tab: tab,
            selectedMemberId: widget.selectedMemberId,
          );
    if (runtime != null &&
        !runtime.state.historyHydrated &&
        runtime.state.messages.isEmpty) {
      return null;
    }
    return sendTransactionLanded(
      chat,
      widget.session,
      widget.selectedMemberId,
      tx,
    );
  }

  String _mailboxSeatKey() => historySeatKey(
    sessionId: widget.session.sessionId,
    selectedMemberId: widget.selectedMemberId,
  );

  /// Drop Queued rows on seat change without promoting them as consumed.
  void _clearMailboxQueuedUi() {
    _mailboxQueuedSeats.clear();
    _mailboxQueuedClearToken++;
    if (mounted) setState(() {});
  }

  void _toggleFind() {
    setState(() => _findVisible = !_findVisible);
    if (_findVisible) {
      _findFocusNode.requestFocus();
    } else {
      _closeFind();
    }
  }

  /// Opens the find bar without toggling it closed (transcript right-click
  /// menu). The bar's field autofocuses when newly mounted.
  void _openFind() {
    if (!_findVisible) {
      setState(() => _findVisible = true);
    }
    _findFocusNode.requestFocus();
  }

  /// Opens the user-message jump dialog and locates the chosen bubble (the
  /// transcript right-click menu). Uses the same outline data as the rail.
  Future<void> _openUserMessageJump() async {
    final seat = _seat;
    if (seat == null) return;
    final entries = buildChatOutline(
      seat.loadedMessages,
      emptyPreview: context.l10n.chat.userMessageRailEmptyPreview,
    );
    final picked = await showUserMessageJumpDialog(
      context: context,
      entries: entries,
      initialId: _visibleOwnerId.value,
    );
    if (picked == null || !mounted) return;
    await _locateOutlineEntry(picked);
  }

  Future<void> _locateOutlineEntry(ChatOutlineEntry entry) => _locator.locate(
    id: entry.id,
    index: entry.messageIndex,
    highlight: false,
    animate: true,
  );

  void _closeFind() {
    _findController.clear();
    _findQueryController.clear();
    setState(() {
      _findVisible = false;
      _locateHighlightId = null;
    });
    _revealController.clear();
  }

  void _navigateFindTo(TranscriptHit hit) {
    unawaited(_locator.locate(id: hit.messageId, index: hit.messageIndex));
  }

  @override
  void dispose() {
    _awaitingIdleGraceTimer?.cancel();
    _awaitingIdleGraceTimer = null;
    _acpSnapshotPoll?.cancel();
    _acpSnapshotPoll = null;
    unawaited(_contentInvalidationSub?.cancel());
    _contentInvalidationSub = null;
    unawaited(_contentStreamSub?.cancel());
    _contentStreamSub = null;
    unawaited(_operatorMailboxSub.cancel());
    unawaited(_acpRuntimeSub?.cancel());
    _acpRuntimeSub = null;
    _controller.removeListener(_onComposeChanged);
    _voice.dispose();
    final live = _liveRefresh;
    _liveRefresh = null;
    _liveRefreshScope = null;
    unawaited(live?.stop() ?? Future<void>.value());
    _taskBoardController?.dispose();
    _taskBoardController = null;
    unawaited(_mailboxQueued.close());
    _subagentPreview.dispose();
    _clip.dispose();
    _controller.dispose();
    _focusNode.dispose();
    _findQueryController.dispose();
    _findFocusNode.dispose();
    _findController.dispose();
    _revealController.dispose();
    _visibleOwnerId.dispose();
    _locator.cancel();
    _emptyRuntime.close();
    _submitBusy.dispose();
    _userStoppedTurn.dispose();
    super.dispose();
  }

  void _onComposeChanged() {
    if (_suppressComposeDraftPersistence) return;
    unawaited(
      composeDraftCache
          .saveSession(
            widget.session.workspaceId,
            widget.session.sessionId,
            ComposeDraft(
              text: _controller.text,
              tokens: _controller.document.tokens,
            ),
            storage: homeStorageOf(context),
          )
          .catchError((Object error, StackTrace stackTrace) {
            // Best-effort persistence: an unawaited save must not surface as an
            // unhandled async error.
            appLogger.w(
              '[compose] persisted draft save failed '
              'session=${widget.session.sessionId}',
              error: error,
              stackTrace: stackTrace,
            );
          }),
    );
  }

  Future<void> _hydrateComposeDraft() async {
    final generation = _composeDraftSeedGeneration;
    final draft = await composeDraftCache.hydrateSession(
      widget.session.workspaceId,
      widget.session.sessionId,
      storage: homeStorageOf(context),
      shouldSeed: () =>
          mounted &&
          generation == _composeDraftSeedGeneration &&
          _controller.text.isEmpty,
    );
    if (!mounted ||
        generation != _composeDraftSeedGeneration ||
        _controller.text.isNotEmpty ||
        draft == null ||
        draft.isEmpty) {
      return;
    }
    _controller.value = TextEditingValue(
      text: draft.text,
      selection: TextSelection.collapsed(offset: draft.text.length),
    );
    _controller.restoreDocument(draft.tokens);
  }

  /// Submission owns recovery via the optimistic / failed history bubble —
  /// clear compose drafts as soon as send starts so remount/hydrate cannot
  /// put the same text back into the field.
  ///
  /// When [holdListenerSuppress] is true (PTY deliver in flight), the compose
  /// change listener stays muted until the caller clears
  /// [_suppressComposeDraftPersistence]. Follow-up enqueue passes false so the
  /// field is immediately editable again.
  Future<void> _discardComposeDraftForSubmit({
    bool holdListenerSuppress = true,
  }) async {
    _composeDraftSeedGeneration++;
    _suppressComposeDraftPersistence = true;
    composeDraftCache.clearSessionDraft(widget.session.sessionId);
    // Clear the visible field on the tap frame. The persistent clear below is
    // disk I/O and must not keep already-sent text on screen while it runs.
    if (mounted) {
      _controller.clear();
      _clip.clear();
    }
    try {
      await composeDraftCache.clearSessionPersistent(
        widget.session.workspaceId,
        widget.session.sessionId,
        storage: homeStorageOf(context),
      );
    } on Object catch (error, stackTrace) {
      // Best-effort cleanup: a failed disk clear must not block the delivery.
      appLogger.w(
        '[compose] persisted draft clear failed '
        'session=${widget.session.sessionId}',
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (!mounted) return;
    if (!holdListenerSuppress) {
      _suppressComposeDraftPersistence = false;
    }
  }

  bool get _isSubmitting =>
      _submitBusy.value || _submitLock.isBusy || widget.isSubmitting;

  String get _workspaceRoot => _workspaceRootFor(_locateSession);

  WorkspaceLaunchContext get _launchContext =>
      _launchContextFor(_locateSession);

  /// Transcript locate / work-root session: the cubit document once hydrated,
  /// otherwise the widget snapshot (list-row stub until [hydrateSessionDocument]).
  AppSession get _locateSession =>
      _sessionFromCubit(context.read<ChatCubit>()) ?? widget.session;

  String _workspaceRootFor(AppSession session) {
    final work = session.workDirsForMember(
      widget.selectedMemberId,
      folders: _launchContextFor(session).folderCatalog,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
    );
    if (work.workingDirectory.isNotEmpty) return work.workingDirectory;
    return session.firstFolderPath;
  }

  WorkspaceLaunchContext _launchContextFor(AppSession session) =>
      WorkspaceLaunchContext(
        session: session,
        workspace: widget.workspace,
        usesPosixPaths: homeStorageOf(context).usesPosixPaths,
      );

  Future<_HistoryLoadOutcome> _loadHistory({bool force = false}) {
    if (force) return _loadHistoryImpl(force: true);
    final inFlight = _historyLoadInFlight;
    if (inFlight != null) return inFlight;
    final future = _loadHistoryImpl(force: false);
    _historyLoadInFlight = future;
    future.whenComplete(() {
      if (identical(_historyLoadInFlight, future)) {
        _historyLoadInFlight = null;
      }
    }).ignore();
    return future;
  }

  Future<_HistoryLoadOutcome> _loadHistoryImpl({required bool force}) async {
    final seat = _seat;
    if (seat == null) return _HistoryLoadOutcome.deferred;
    final chat = context.read<ChatCubit>();
    final running = chat.isMemberRunning(
      sessionId: widget.session.sessionId,
      memberId: _shellMemberId,
    );
    // Cold seats only load when hot (visible or running). Check this BEFORE
    // hydrating: offstage restored tabs must not read session docs on boot.
    if (!force &&
        !isHistorySeatHot(
          routeActive: widget.routeActive,
          isMemberRunning: running,
        )) {
      appLogger.d(
        '[history-defer] not-hot skip session=${widget.session.sessionId} '
        'member=$_shellMemberId routeActive=${widget.routeActive} '
        'running=$running',
      );
      await _liveRefresh?.stop();
      return _HistoryLoadOutcome.deferred;
    }
    final ready =
        seat.state.status == AiHistoryViewStatus.ready &&
        seat.state.sessionId == widget.session.sessionId &&
        seat.state.memberId == widget.selectedMemberId;
    // A list-row stub carries no members/provider, and a legacy index may omit
    // the persisted CLI (resolver falls back to claude), so the cold parse
    // could locate the wrong transcript. Hydrate BEFORE deciding ACP vs PTY:
    // a mixed ACP stub has no member binding and would otherwise be treated
    // as a PTY seat, producing a false "no history" on app startup.
    var session = widget.session;
    if (!ready || force) {
      final hydrated = await chat.hydrateSessionDocument(
        session.workspaceId,
        session.sessionId,
      );
      if (!mounted) return _HistoryLoadOutcome.deferred;
      if (hydrated != null) session = hydrated;
    }
    final usesAcp = _usesAcpTranscriptFor(session);
    if (usesAcp) {
      await _stopLiveRefreshForAcp();
      final acpRuntime = widget.acpRuntime;
      if (acpRuntime == null) {
        await _loadAcpTranscriptSnapshot(session: session);
      } else {
        _syncAcpMessages(acpRuntime);
      }
      return _HistoryLoadOutcome.acp;
    }
    final launchContext = _launchContextFor(session);
    final workingDirectory = _workspaceRootFor(session);
    if (force) {
      await seat.load(
        session: session,
        memberId: widget.selectedMemberId,
        launchContext: launchContext,
        team: widget.team,
        workingDirectory: workingDirectory,
        force: true,
      );
      if (!mounted) return _HistoryLoadOutcome.deferred;
      _maybeStartLiveRefreshForRunningPty();
      _syncAwaitingFromWorkingSessions(chat.state);
      if (seat.state.awaitingAssistant) {
        unawaited(_startLiveRefresh(skipInitialRefresh: true));
      }
      return _HistoryLoadOutcome.pty;
    }
    await seat.softReloadOrLoad(
      session: session,
      memberId: widget.selectedMemberId,
      launchContext: launchContext,
      team: widget.team,
      workingDirectory: workingDirectory,
    );
    if (!mounted) return _HistoryLoadOutcome.deferred;
    _maybeStartLiveRefreshForRunningPty();
    _syncAwaitingFromWorkingSessions(chat.state);
    if (seat.state.awaitingAssistant) {
      unawaited(_startLiveRefresh(skipInitialRefresh: true));
    }
    return _HistoryLoadOutcome.pty;
  }

  /// Single entry for "this seat's hot state may have changed": load a cold hot
  /// seat, otherwise (re)start or stop live refresh.
  Future<void> _refreshWhenHot() async {
    if (!mounted) return;
    if (_usesAcpTranscript) {
      await _loadHistoryThenHydratePersistedPendingUsers();
      return;
    }
    final seat = _seat;
    final running = context.read<ChatCubit>().isMemberRunning(
      sessionId: widget.session.sessionId,
      memberId: _shellMemberId,
    );
    if (!isHistorySeatHot(
      routeActive: widget.routeActive,
      isMemberRunning: running,
    )) {
      await _liveRefresh?.stop();
      return;
    }
    final ready =
        seat != null &&
        seat.state.status == AiHistoryViewStatus.ready &&
        seat.state.sessionId == widget.session.sessionId &&
        seat.state.memberId == widget.selectedMemberId;
    if (!ready) {
      await _loadHistoryThenHydratePersistedPendingUsers();
      return;
    }
    _maybeStartLiveRefreshForRunningPty();
  }

  /// Terminal-less ACP transcript: an attached cubit, a personal ACP session,
  /// or the selected mixed ACP seat (before that seat's cubit is attached).
  /// Any of these must skip PTY history load / live-refresh.
  bool get _usesAcpTranscript => _usesAcpTranscriptFor(widget.session);

  bool _usesAcpTranscriptFor(AppSession session) =>
      widget.acpRuntime != null ||
      isAcpChatSession(session) ||
      isAcpChatSeat(session, widget.selectedMemberId);

  /// PTY shells for Simple seats are keyed by [AppSession.sessionId].
  String get _shellMemberId => shellMemberIdForHistory(
    sessionId: widget.session.sessionId,
    selectedMemberId: widget.selectedMemberId,
  );

  String get _followUpSeatKey =>
      followUpSeatKey(widget.session.sessionId, _shellMemberId);

  void _notifyFollowUpMemberWorking(ChatCubit chat) {
    chat.notifyFollowUpMemberWorking(
      widget.session.sessionId,
      _shellMemberId,
      working: chat.isMemberWorking(widget.session.sessionId, _shellMemberId),
    );
  }

  void _onUserStoppedTurn() {
    if (_userStoppedTurn.value) return;
    _userStoppedTurn.value = true;
    _seat?.flushHeldTip(endAwaiting: true);
    final chat = context.read<ChatCubit>();
    final sessionId = widget.session.sessionId;
    // Stop during a send: cancel the send transaction (not just the PTY turn)
    // and hand the prompt back to the compose field. A failed row is already
    // retryable — Stop there must not overwrite the draft. `endOperatorDeliveryInFlight`
    // below still owns the PTY turn-stop path.
    final tx = chat.podFor(sessionId)?.sends.head;
    final cancellable =
        tx != null &&
        (tx.phase == SendPhase.submitted ||
            tx.phase == SendPhase.launching ||
            tx.phase == SendPhase.delivering ||
            tx.phase == SendPhase.accepted);
    if (cancellable) {
      chat.cancelSend(sessionId, tx.id);
      if (tx.intent.text.isNotEmpty) {
        _controller.text = tx.intent.text;
      }
    }
    chat.endOperatorDeliveryInFlight(sessionId);
  }

  /// Starting tip without PTY working yet — still offer Stop to cancel wait.
  bool _composeTurnStarting(ChatCubit chat) {
    if (_userStoppedTurn.value) return false;
    final rawWorking = chat.isMemberWorking(
      widget.session.sessionId,
      _shellMemberId,
    );
    if (rawWorking) return false;
    return _isSubmitting ||
        _historyContinueInFlight ||
        (_seat?.state.awaitingAssistant ?? false);
  }

  void _clearStoppedTurnIfSeatIdle(ChatCubit chat) {
    if (!_userStoppedTurn.value) return;
    if (chat.isMemberWorking(widget.session.sessionId, _shellMemberId)) {
      return;
    }
    _userStoppedTurn.value = false;
  }

  Future<void> _stopLiveRefreshForAcp() async {
    await _liveRefresh?.stop();
    _liveRefresh = null;
    _liveRefreshScope = null;
  }

  void _maybeStartLiveRefreshForRunningPty() {
    if (!mounted) return;
    if (_usesAcpTranscript) {
      unawaited(_stopLiveRefreshForAcp());
      return;
    }
    final running = context.read<ChatCubit>().isMemberRunning(
      sessionId: widget.session.sessionId,
      memberId: _shellMemberId,
    );
    final hot = isHistorySeatHot(
      routeActive: widget.routeActive,
      isMemberRunning: running,
    );
    if (!hot) {
      appLogger.d(
        '[live-refresh-diag] not-hot stop '
        'session=${widget.session.sessionId} member=$_shellMemberId '
        'routeActive=${widget.routeActive} running=$running',
      );
      unawaited(_liveRefresh?.stop() ?? Future<void>.value());
      return;
    }
    final seat = _seat;
    final skip = shouldSkipLiveRefreshInitialSoftReload(
      hasOptimisticPending: seat?.hasOptimisticPending ?? false,
      awaitingAssistant: seat?.state.awaitingAssistant ?? false,
    );
    appLogger.d(
      '[live-refresh-diag] maybe-start '
      'session=${widget.session.sessionId} member=$_shellMemberId '
      'skip=$skip',
    );
    unawaited(_startLiveRefresh(skipInitialRefresh: skip));
  }

  Future<void> _startLiveRefresh({bool skipInitialRefresh = false}) {
    // 单飞:并发调用(_loadHistory 完成回调、BlocListener working 翻转、
    // didUpdateWidget 在同一异步窗口内触发)共享一条启动链。否则多个调用
    // 都在 resolveSeatRuntime 的 await 前看到 _liveRefresh == null,
    // 各自通过复用检查后各建一个 controller。
    final inFlight = _liveRefreshStartInFlight;
    if (inFlight != null) return inFlight;
    final future = _startLiveRefreshImpl(
      skipInitialRefresh: skipInitialRefresh,
    );
    _liveRefreshStartInFlight = future;
    future.whenComplete(() {
      if (identical(_liveRefreshStartInFlight, future)) {
        _liveRefreshStartInFlight = null;
      }
    }).ignore();
    return future;
  }

  Future<void> _startLiveRefreshImpl({bool skipInitialRefresh = false}) async {
    final seat = _seat;
    if (seat == null) return;
    if (_usesAcpTranscript) {
      await _stopLiveRefreshForAcp();
      return;
    }
    final chat = context.read<ChatCubit>();
    final running = chat.isMemberRunning(
      sessionId: widget.session.sessionId,
      memberId: _shellMemberId,
    );
    final hot = isHistorySeatHot(
      routeActive: widget.routeActive,
      isMemberRunning: running,
    );
    if (!hot) {
      appLogger.d(
        '[live-refresh-diag] impl not-hot '
        'session=${widget.session.sessionId} member=$_shellMemberId '
        'routeActive=${widget.routeActive} running=$running',
      );
      await _liveRefresh?.stop();
      return;
    }
    // 复用:seat 作用域未变时直接 ensureStarted(幂等),不再重建 controller。
    // 旧实现每次调用都"停旧建新",agent 活跃期 working 状态翻转频繁,
    // 同一时刻会并存多个 controller,且被停实例的在途查询仍会跑完。
    final scope =
        '${widget.session.sessionId}|${widget.selectedMemberId}'
        '|${widget.team?.id ?? ''}|${widget.workspace.workspaceId}';
    if (_liveRefresh != null && _liveRefreshScope == scope) {
      await _liveRefresh!.ensureStarted(skipInitialRefresh: skipInitialRefresh);
      return;
    }
    try {
      final historyCubit = context.read<AiHistoryCubit>();
      final loader =
          context
              .read<ChatCubit>()
              .podRuntime(widget.session.sessionId)
              ?.history
              ?.loader ??
          historyCubit.loader;
      appLogger.d(
        '[live-refresh-diag] impl resolve-roots '
        'session=${widget.session.sessionId} member=${widget.selectedMemberId} '
        'skip=$skipInitialRefresh',
      );
      final roots = await loader.resolveSeatRuntime(
        launchContext: _launchContext,
        memberId: widget.selectedMemberId,
      );
      if (!mounted || !identical(_seat, seat)) {
        appLogger.d(
          '[live-refresh-diag] impl bailed (unmounted=${!mounted} '
          'seatChanged=${!identical(_seat, seat)}) '
          'session=${widget.session.sessionId}',
        );
        return;
      }
      final stillRunning = chat.isMemberRunning(
        sessionId: widget.session.sessionId,
        memberId: _shellMemberId,
      );
      if (!isHistorySeatHot(
        routeActive: widget.routeActive,
        isMemberRunning: stillRunning,
      )) {
        appLogger.d(
          '[live-refresh-diag] impl not-hot-after-resolve '
          'session=${widget.session.sessionId} running=$stillRunning',
        );
        await _liveRefresh?.stop();
        return;
      }
      await _liveRefresh?.stop();
      _liveRefreshScope = scope;
      _liveRefresh = AiHistoryLiveRefreshController(
        seat: seat,
        fs: () => roots.filesystem,
        resolveWatchMeta: () => loader.resolveWatchMeta(
          launchContext: _launchContext,
          memberId: widget.selectedMemberId,
          team: widget.team,
          workingDirectory: _workspaceRoot,
        ),
      );
      appLogger.d(
        '[live-refresh-diag] controller created, ensuring started '
        'session=${widget.session.sessionId}',
      );
      await _liveRefresh!.ensureStarted(skipInitialRefresh: skipInitialRefresh);
      appLogger.d(
        '[live-refresh-diag] start completed '
        'session=${widget.session.sessionId}',
      );
    } on Object catch (e, st) {
      // Live refresh is best-effort; seat load already surfaces History errors.
      // Avoid PlatformDispatcher noise when work-context resolve fails (e.g.
      // stale loader after hot reload across AiHistoryLoader API changes).
      appLogger.w(
        '[session-chat] live refresh failed session=${widget.session.sessionId} '
        'member=${widget.selectedMemberId}: $e',
        error: e,
        stackTrace: st,
      );
    }
  }

  Future<void> _stopLiveRefreshForSeatChange() async {
    final previous = _liveRefresh;
    _liveRefresh = null;
    _liveRefreshScope = null;

    /// Drop the stale start single-flight too, or its future can return from
    /// `_startLiveRefresh` and let the new seat miss live refresh until the
    /// next busy/route event.
    _liveRefreshStartInFlight = null;
    await previous?.stop();
  }

  AppSession? _sessionFromCubit(ChatCubit cubit) {
    final id = widget.session.sessionId;
    for (final session in cubit.state.sessions) {
      if (session.sessionId == id) return session;
    }
    return null;
  }

  /// Reactive snapshot for [build] only (`context.select`).
  AppSession? _watchCubitSession(BuildContext context) {
    final identity = seatSelect<ChatCubit, SessionChatIdentity?>(
      context,
      (c) => SessionChatIdentity.tryFromChatState(
        c.state,
        widget.session.sessionId,
      ),
    );
    if (identity == null) return _sessionFromCubit(context.read<ChatCubit>());
    return identity.applyTo(widget.session);
  }

  /// One-shot lookup for event handlers (`context.read`).
  AppSession? _readCubitSession(BuildContext context) =>
      _sessionFromCubit(context.read<ChatCubit>());

  /// Build-only display session (`context.select`). Do not call from handlers.
  AppSession _watchDisplaySession(BuildContext context) =>
      _watchCubitSession(context) ?? widget.session;

  /// Event-handler display session (`context.read`).
  AppSession _readDisplaySession(BuildContext context) =>
      _readCubitSession(context) ?? widget.session;

  TeamProfile? _liveTeamFor(AppSession session, LaunchProfileCubit cubit) {
    if (session.isSimple) return null;
    final teamId = session.sessionTeam.trim();
    if (teamId.isEmpty) return null;
    final profile = cubit.byId(teamId);
    if (profile is TeamProfile) return profile;
    return widget.team;
  }

  /// Build-only live team (`context.watch`). Do not call from handlers.
  /// Build-only live team — uses [context.select] scoped to the session's team
  /// profile so other profile changes do not rebuild this widget. Do not call
  /// from handlers.
  TeamProfile? _watchLiveTeam(BuildContext context) {
    final session = _watchDisplaySession(context);
    if (session.isSimple) return null;
    final teamId = session.sessionTeam.trim();
    if (teamId.isEmpty) return null;
    return seatSelect<LaunchProfileCubit, TeamProfile?>(context, (c) {
      final profile = c.byId(teamId);
      return profile is TeamProfile ? profile : widget.team;
    });
  }

  /// Event-handler live team (`context.read`).
  TeamProfile? _readLiveTeam(BuildContext context) => _liveTeamFor(
    _readDisplaySession(context),
    context.read<LaunchProfileCubit>(),
  );

  String _effectiveMemberId(TeamProfile? team) {
    if (widget.session.isSimple || team == null) return '';
    final mid = widget.selectedMemberId.trim();
    if (mid.isNotEmpty) return mid;
    return team.members.where(TeamMemberNaming.isTeamLead).firstOrNull?.id ??
        team.members.firstOrNull?.id ??
        '';
  }

  TeamMemberConfig? _selectedMember(TeamProfile? team) {
    if (team == null) return null;
    final mid = _effectiveMemberId(team);
    if (mid.isEmpty) return null;
    return team.members.where((m) => m.id == mid).firstOrNull;
  }

  AgentId _lockedCli({
    required AppSession session,
    required TeamProfile? team,
    required List<CliPreset> presets,
  }) {
    if (session.isSimple) {
      return session.cli == null ? kDefaultAgentId : session.cli!;
    }
    if (team == null) return kDefaultAgentId;
    final memberId = _effectiveMemberId(team);
    final member = _selectedMember(team);
    return SessionMemberCliResolver.resolve(
      persistedSession: session,
      team: team,
      memberId: memberId.isNotEmpty ? memberId : (member?.id ?? ''),
      globalPresets: presets,
      cliForMember: (t, id, {List<CliPreset> globalPresets = const []}) {
        final m = (member != null && member.id == id)
            ? member
            : () {
                for (final x in t.members) {
                  if (x.id == id) return x;
                }
                return null;
              }();
        if (m != null) {
          return memberLaunchCli(
            team: t,
            member: m,
            globalPresets: globalPresets,
          );
        }
        return t.cli;
      },
    );
  }

  Future<void> _attachFiles() async {
    if (_isSubmitting) return;
    await pickAndInsertComposeFileReferences(
      controller: _controller,
      workspaceRoot: _workspaceRoot,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
      filesystem: homeStorageOf(context).fs,
      pickPaths: () => showLocalFileSelection(
        context,
        options: const TpFileSelectionOptions(allowMultiple: true),
      ),
    );
    if (!mounted) return;
    _focusNode.requestFocus();
  }

  /// Attach picker for the inline user-message editor: same path rules as the
  /// composer, but the editor inserts the returned refs into its own field.
  Future<List<String>> _pickEditAttachments() async {
    final storage = homeStorageOf(context);
    final paths = await showLocalFileSelection(
      context,
      options: const TpFileSelectionOptions(allowMultiple: true),
    );
    if (paths == null || paths.isEmpty) return const [];
    return composeFileReferencesFromPaths(
      paths: paths,
      workspaceRoot: _workspaceRoot,
      usesPosixPaths: storage.usesPosixPaths,
      filesystem: storage.fs,
    );
  }

  Future<bool> _pasteComposeImage() async {
    if (_isSubmitting) return false;
    final pasted = await pasteComposeImageAttachment(
      controller: _controller,
      workspaceRoot: _workspaceRoot,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
    );
    return pasted;
  }

  Future<HistoryContinueSubmitResult> _handleComposeSubmit(String text) async {
    if (_isSubmitting) return const HistoryContinueSubmitResult.failed();
    final trimmed = text.trim();
    final selectedMemberId = widget.selectedMemberId;
    final chat = context.read<ChatCubit>();
    final permissionWaiting =
        AgentPermissionAttentionBanner.isSelectedSeatWaiting(
          attention: context.read<AgentAttentionCubit>(),
          session: widget.session,
          selectedMemberId: selectedMemberId,
        );
    final memberWorking =
        chat.isMemberWorking(widget.session.sessionId, _shellMemberId) &&
        !_userStoppedTurn.value;
    final registry = AgentCatalogScope.of(context);
    final lockedCli = _lockedCli(
      session: _readDisplaySession(context),
      team: _readLiveTeam(context),
      presets: context.read<CliPresetsCubit>().state.presets,
    );
    final supportsTurnInterrupt =
        registry
            .capability<TerminalBehaviorCapability>(lockedCli)
            ?.supportsTurnInterrupt ??
        false;
    final action = resolveHistoryComposeSubmitAction(
      permissionWaiting: permissionWaiting,
      memberWorking: memberWorking,
      trimmedText: trimmed,
      supportsTurnInterrupt: supportsTurnInterrupt,
    );

    var delivered = false;
    dispatchHistoryComposeSubmit(
      action: action,
      text: trimmed,
      onEnqueue: (queued) {
        chat.followUpQueue.enqueue(_followUpSeatKey, queued);
        unawaited(_discardComposeDraftForSubmit(holdListenerSuppress: false));
        _notifyFollowUpMemberWorking(chat);
      },
      onDeliver: (_) {
        delivered = true;
        _userStoppedTurn.value = false;
      },
    );
    if (!delivered) return const HistoryContinueSubmitResult.failed();

    return await _deliverComposeMessage(
      trimmed,
      retryRecord: _editingFailedMessage,
    );
  }

  Future<HistoryContinueSubmitResult> _deliverComposeMessage(
    String text, {
    FailedMessageRecord? retryRecord,
    bool clearCompose = true,
  }) async {
    if (text.isEmpty) return const HistoryContinueSubmitResult.failed();
    // Read before any await so the ACP race fallback below does not touch
    // BuildContext across an async gap.
    final chat = context.read<ChatCubit>();
    // Terminal-less ACP session: the ACP runtime owns the turn and the
    // app-side transcript. The failed-message store is a PTY delivery concern —
    // a persisted pending record here would never be reconciled (the cubit's
    // messages are the single source) and would leak a stale bubble. Deliver
    // straight to the runtime and skip the pending-record machinery entirely.
    // Do not fall through to PTY inject when the runtime cubit is not
    // attached yet — that path waits up to 10 minutes for a shell that
    // ACP sessions never spawn.
    if (_usesAcpTranscript) {
      final acpRuntime = widget.acpRuntime;
      if (acpRuntime == null && !isAcpChatSession(widget.session)) {
        // A mixed ACP seat has no lazy attach-then-send funnel; failing is
        // safer than leaking into the host's PTY delivery (which waits for a
        // shell these seats never spawn).
        return const HistoryContinueSubmitResult.failed();
      }
      // Paint the optimistic user bubble on the tap frame, before ANY await:
      // clearing the compose draft is disk/SSH I/O and lazy attach / hydrate
      // can take seconds. Both ACP branches own the turn through the same seat
      // overlay; the hydrated runtime publish is the only point that replaces
      // it (adoptExternalMessages with dropPendings=true).
      final seat = _seat;
      seat?.enqueuePendingUser(text);
      if (clearCompose) {
        await _discardComposeDraftForSubmit();
      }
      if (acpRuntime == null) {
        final result = await widget.onSubmit(text);
        if (!result.ok) seat?.removePendingMatching(text);
        return result;
      }
      final sent = acpRuntime.sendPrompt(text);
      if (!sent) {
        // sendPrompt refused the turn (already in turn / ended). Drop the
        // overlay so a message that never started leaves no fake bubble.
        seat?.removePendingMatching(text);
        if (!acpRuntime.isClosed && acpRuntime.state.inTurn) {
          // Race: the compose gate saw an idle seat, but the runtime latched a
          // turn before `sendPrompt` ran. Queue it instead of losing it.
          chat.followUpQueue.enqueue(_followUpSeatKey, text);
          _notifyFollowUpMemberWorking(chat);
          return const HistoryContinueSubmitResult(
            ok: true,
            channel: HistoryContinueChannel.pty,
          );
        }
        return const HistoryContinueSubmitResult(
          ok: false,
          channel: HistoryContinueChannel.pty,
        );
      }
      return const HistoryContinueSubmitResult(
        ok: true,
        channel: HistoryContinueChannel.pty,
      );
    }
    final selectedMemberId = widget.selectedMemberId;
    if (AgentPermissionAttentionBanner.isSelectedSeatWaiting(
      attention: context.read<AgentAttentionCubit>(),
      session: widget.session,
      selectedMemberId: selectedMemberId,
    )) {
      return const HistoryContinueSubmitResult.failed();
    }

    final seat = _seat;
    if (seat == null) return const HistoryContinueSubmitResult.failed();
    // Peek before connect so mailbox continues skip optimistic thread pending.
    // onSubmit re-resolves after connect; rollback if peek was wrong.
    final peek =
        widget.peekContinueChannel?.call() ?? HistoryContinueChannel.pty;
    final optimisticPty = peek == HistoryContinueChannel.pty;
    final retryingRecord = retryRecord?.copyWith(text: text);
    // Flip the busy state before the pending-record write: the send button must
    // react on the tap frame. That write is disk I/O and must not gate the
    // first visible feedback (mobile storage / a contended store lock can take
    // long enough to read as an ignored tap).
    _historyContinueInFlight = true;
    _submitBusy.value = true;
    try {
      final pendingRecord = retryingRecord != null
          ? await seat.retryPendingUser(
              store: _failedMessageStore,
              workspaceId: widget.session.workspaceId,
              sessionId: widget.session.sessionId,
              record: retryingRecord,
            )
          : optimisticPty
          ? await seat.persistPendingUser(
              store: _failedMessageStore,
              workspaceId: widget.session.workspaceId,
              sessionId: widget.session.sessionId,
              text: text,
            )
          : null;
      if (!mounted) return const HistoryContinueSubmitResult.failed();
      if (optimisticPty) {
        _syncAwaitingFromWorkingSessions(context.read<ChatCubit>().state);
      }
      // Clear drafts as soon as send starts. Recovery for failed delivery is
      // the optimistic / failed history bubble — not the compose field.
      if (clearCompose) {
        await _discardComposeDraftForSubmit();
      }

      final result = await _submitLock.run(() => widget.onSubmit(text));
      if (!mounted) return const HistoryContinueSubmitResult.failed();
      if (!result.ok) {
        _suppressComposeDraftPersistence = false;
        _cancelAwaitingIdleGrace();
        if (pendingRecord != null) {
          await seat.markPendingFailed(
            store: _failedMessageStore,
            workspaceId: widget.session.workspaceId,
            sessionId: widget.session.sessionId,
            record: pendingRecord,
          );
        }
        if (retryingRecord != null) {
          _editingFailedMessage = retryingRecord.copyWith(
            status: FailedMessageStatus.failed,
          );
        }
        setState(() {});
        return result;
      }

      if (retryingRecord != null) _editingFailedMessage = null;
      if (!mounted) return result;

      if (result.isMailbox) {
        _cancelAwaitingIdleGrace();
        if (optimisticPty) seat.removePendingMatching(text);
        if (pendingRecord != null) {
          await _failedMessageStore.remove(
            widget.session.workspaceId,
            widget.session.sessionId,
            pendingRecord.id,
          );
        }
        final mailId = result.mailId!;
        _mailboxQueuedSeats[mailId] = _mailboxSeatKey();
        _mailboxQueued.add(PendingUserMessage(id: mailId, content: text));
        setState(() {});
        // Mailbox text is not in the CLI transcript — skip live refresh churn.
        return result;
      }

      if (!optimisticPty && pendingRecord == null) {
        // Peek said mailbox but post-connect path was PTY — show the bubble now.
        seat.enqueuePendingUser(text);
        _syncAwaitingFromWorkingSessions(context.read<ChatCubit>().state);
      }
      // Keep the optimistic bubble until the CLI transcript gains a user turn
      // (_reconcilePendings). Removing here left History blank while the CLI
      // was still processing.
      unawaited(_startLiveRefresh());
      return result;
    } finally {
      _historyContinueInFlight = false;
      if (mounted) {
        _submitBusy.value = false;
        _suppressComposeDraftPersistence = false;
        // Stop during Starting may race deliver settle — keep tip cleared.
        if (_userStoppedTurn.value) {
          _seat?.flushHeldTip(endAwaiting: true);
        }
      }
    }
  }

  Future<FailedMessageRecord?> _loadFailedMessage(String messageId) async {
    final seat = _seat;
    if (seat == null) return null;
    final scope = HistoryHydrationScope(
      seat: seat,
      sessionId: widget.session.sessionId,
      memberId: widget.selectedMemberId,
    );
    final records = await _failedMessageStore.load(
      widget.session.workspaceId,
      widget.session.sessionId,
    );
    if (!mounted ||
        !scope.isCurrent(
          seat: _seat,
          sessionId: widget.session.sessionId,
          memberId: widget.selectedMemberId,
        )) {
      return null;
    }
    for (final record in records) {
      if (record.id == messageId &&
          record.status == FailedMessageStatus.failed) {
        return record;
      }
    }
    return null;
  }

  Future<void> _retryFailedMessage(String messageId) async {
    if (_isSubmitting || !_retryingFailedMessageIds.add(messageId)) return;
    try {
      final record = await _loadFailedMessage(messageId);
      if (record == null || !mounted) return;
      await _deliverComposeMessage(
        record.text,
        retryRecord: record,
        clearCompose: false,
      );
    } finally {
      _retryingFailedMessageIds.remove(messageId);
    }
  }

  /// Re-runs a failed send transaction in place.
  ///
  /// The cubit prefers the ports recorded at send time; [_historySendPorts] is
  /// the fallback for a row recovered from the journal after a restart.
  void _retrySend(String id) {
    context.read<ChatCubit>().retrySend(
      widget.session.sessionId,
      id,
      ports: _historySendPorts(),
    );
  }

  /// Ports for re-sending on an already-open history seat.
  ///
  /// The channel reuses [SessionChatView.onSubmit], which already routes ACP vs
  /// PTY and connects on demand. Only the restart fallback needs this: a row
  /// recorded in this process's store keeps its original ports.
  SendPorts _historySendPorts() {
    final chat = context.read<ChatCubit>();
    return SendPorts(
      session: const _RecoveredSendSessionPort(),
      channel: PtySendChannel(
        (tx) async => (await widget.onSubmit(tx.intent.text)).ok,
      ),
      transcript: SendTranscriptProbe(
        hasLanded: (tx) => sendTransactionLanded(
          chat,
          widget.session,
          widget.selectedMemberId,
          tx,
        ),
      ),
    );
  }

  Future<void> _retryLaunchOrLatestFailed() async {
    await runLaunchErrorCardRetry(
      loadRecords: () => _failedMessageStore.load(
        widget.session.workspaceId,
        widget.session.sessionId,
      ),
      retryFailed: (record) async {
        if (!mounted) return true;
        final permissionWaiting =
            AgentPermissionAttentionBanner.isSelectedSeatWaiting(
              attention: context.read<AgentAttentionCubit>(),
              session: widget.session,
              selectedMemberId: widget.selectedMemberId,
            );
        if (_seat == null || permissionWaiting) return false;
        if (_isSubmitting || !_retryingFailedMessageIds.add(record.id)) {
          return true;
        }
        try {
          if (!mounted) return true;
          await _deliverComposeMessage(
            record.text,
            retryRecord: record,
            clearCompose: false,
          );
          return true;
        } finally {
          _retryingFailedMessageIds.remove(record.id);
        }
      },
      reconnectOnly: () => widget.onRetry?.call(),
    );
  }

  void _cancelAwaitingIdleGrace() {
    _awaitingIdleGraceTimer?.cancel();
    _awaitingIdleGraceTimer = null;
  }

  void _scheduleAwaitingIdleGrace() {
    if (_awaitingIdleGraceTimer != null) return;
    _awaitingIdleGraceTimer = Timer(historyAwaitingIdleGrace, () {
      _awaitingIdleGraceTimer = null;
      if (!mounted) return;
      final seat = _seat;
      if (seat == null || !seat.state.awaitingAssistant) return;
      final cubit = context.read<ChatCubit>();
      final chat = cubit.state;
      final sid = widget.session.sessionId;
      final working = chat.isSessionBusy(sid);
      if (working) {
        // Working rose during grace — latch via normal sync.
        seat.applyWorkingSessionSync(
          sessionWorking: true,
          sessionConnecting: _podConnecting(cubit, sid),
          memberRunning: cubit.isMemberRunning(
            sessionId: sid,
            memberId: _shellMemberId,
          ),
          historyContinueInFlight: _historyContinueInFlight,
        );
        return;
      }
      // Still idle after grace — settle Starting/Running.
      seat.flushHeldTip(endAwaiting: true);
    });
  }

  void _syncAwaitingFromWorkingSessions(ChatState chat, {ChatCubit? cubit}) {
    final seat = _seat;
    if (seat == null) return;
    final sid = widget.session.sessionId;
    final chatCubit = cubit ?? context.read<ChatCubit>();
    final action = seat.applyWorkingSessionSync(
      sessionWorking: chat.isSessionBusy(sid),
      sessionConnecting: _podConnecting(chatCubit, sid),
      memberRunning: context.read<ChatCubit>().isMemberRunning(
        sessionId: sid,
        memberId: _shellMemberId,
      ),
      historyContinueInFlight: _historyContinueInFlight,
    );
    switch (action) {
      case HistoryAwaitingWorkingAction.none:
      case HistoryAwaitingWorkingAction.resetLatch:
      case HistoryAwaitingWorkingAction.latchWorking:
      case HistoryAwaitingWorkingAction.clearAwaiting:
        _cancelAwaitingIdleGrace();
        return;
      case HistoryAwaitingWorkingAction.deferWhileStarting:
        // Keep Starting; cancel any grace started before connect began.
        _cancelAwaitingIdleGrace();
        return;
      case HistoryAwaitingWorkingAction.scheduleGraceClear:
        _scheduleAwaitingIdleGrace();
        return;
    }
  }

  /// Whether this session is currently connecting, derived from its own pod
  /// phase.
  static bool _podConnecting(ChatCubit cubit, String sessionId) =>
      cubit.podFor(sessionId)?.phase.isLaunching ?? false;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tpSpacing;
    final viewToggle = widget.viewToggle;
    final controller = _taskBoardController;
    // The task-board pill is independent of the Chat/Terminal toggle: ACP seats
    // are chat-only (so they pass no toggle) but still own a task board. The
    // panel collapses to nothing when it has neither tasks nor a leading
    // control, so the overlay is harmless for every seat.
    Widget capsule() => AiMessageStringsScope(
      strings: aiMessageStringsFromL10n(context.l10n),
      child: controller == null
          ? AiTaskBoardPanel(items: const [], collapsedLeading: viewToggle)
          : ListenableBuilder(
              listenable: controller,
              builder: (context, _) => AiTaskBoardPanel(
                items: controller.board.aiItems,
                collapsedLeading: viewToggle,
              ),
            ),
    );
    return Stack(
      children: [
        Positioned.fill(child: _buildContent(context)),
        Positioned(top: spacing.sm, right: spacing.sm, child: capsule()),
      ],
    );
  }

  /// The compose section subscribes to the ACP runtime's small UI snapshot
  /// through [AcpRuntimeScope]. The runtime is tab-scoped (owned by the
  /// ChatTabStore), not app-scoped, and is passed down as a nullable
  /// constructor arg.
  ///
  /// The scope widget is ALWAYS present. A rewind edit stops and relaunches
  /// the seat, which flips `tab.acpRuntime` through null; swapping this root
  /// between a bare child and another widget type would remount the whole chat
  /// subtree (message thread, scroll offset, cached bodies) — a visible flash
  /// per flip. The nullable scope keeps the type stable without a fake cubit.
  Widget _provideAcpRuntime(Widget child) =>
      AcpRuntimeScope(runtime: widget.acpRuntime, child: child);

  Widget _buildContent(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final session = _watchDisplaySession(context);
    final team = _watchLiveTeam(context);
    final selectedMemberId = widget.selectedMemberId;

    final registry = AgentCatalogScope.of(context);

    // lockedCli is still needed by the parent for historyCap (subagent tools).
    final presets = seatSelect<CliPresetsCubit, List<CliPreset>>(
      context,
      (c) => c.state.presets,
    );
    final lockedCli = _lockedCli(
      session: session,
      team: team,
      presets: presets,
    );
    final historyCap = registry.capability<AiHistoryCapability>(lockedCli);
    watchSessionSeatWorking(
      context,
      workspaceId: widget.session.workspaceId,
      sessionId: widget.session.sessionId,
      memberId: _shellMemberId,
    );
    return ShortcutFocus(
      // The chat page owns Mod+F (find bar). Claimed so the global workspace
      // search / other Mod+F global commands stay suppressed here.
      claims: {
        KeyChord(key: 'f', mods: [KeyChordMod.mod]),
      },
      child: Shortcuts(
        shortcuts: <ShortcutActivator, Intent>{
          // Ctrl+F (Linux/Windows) and Cmd+F (macOS) both toggle the find bar;
          // only the platform-matching activator fires for a given key press.
          const SingleActivator(LogicalKeyboardKey.keyF, control: true):
              const _ChatFindToggleIntent(),
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
              const _ChatFindToggleIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            _ChatFindToggleIntent: CallbackAction<_ChatFindToggleIntent>(
              onInvoke: (_) {
                _toggleFind();
                return null;
              },
            ),
          },
          child: MultiBlocListener(
            listeners: [
              BlocListener<ChatCubit, ChatState>(
                listenWhen: (previous, current) =>
                    previous.isSessionBusy(widget.session.sessionId) !=
                    current.isSessionBusy(widget.session.sessionId),
                listener: (context, state) {
                  _syncAwaitingFromWorkingSessions(state);
                  unawaited(_refreshWhenHot());
                  final chat = context.read<ChatCubit>();
                  _notifyFollowUpMemberWorking(chat);
                  _clearStoppedTurnIfSeatIdle(chat);
                },
              ),
              BlocListener<MemberPresenceCubit, MemberPresenceState>(
                listenWhen: (previous, current) {
                  const offline = MemberPresence.offline();
                  return (previous.presence[_shellMemberId] ?? offline) !=
                      (current.presence[_shellMemberId] ?? offline);
                },
                listener: (context, _) {
                  _notifyFollowUpMemberWorking(context.read<ChatCubit>());
                },
              ),
            ],
            child: ColoredBox(
              color: cs.surface,
              child:
                  BlocSelector<
                    LayoutCubit,
                    LayoutState,
                    ({
                      bool expandReasoning,
                      bool expandTools,
                      bool expandLatest,
                      bool autoOpenSubagentPreview,
                      ContentDisplayMode userMessageMode,
                      ContentDisplayMode chatCodeBlockMode,
                    })
                  >(
                    selector: (s) => (
                      expandReasoning: s.preferences.cotExpandReasoningOnOpen,
                      expandTools: s.preferences.cotExpandToolsOnOpen,
                      expandLatest: s.preferences.cotExpandLatestOnOpen,
                      autoOpenSubagentPreview:
                          s.preferences.autoOpenSubagentPreview,
                      userMessageMode: s.preferences.chatUserMessageMode,
                      chatCodeBlockMode: s.preferences.chatCodeBlockMode,
                    ),
                    builder: (context, prefs) {
                      final expandReasoning = prefs.expandReasoning;
                      final expandTools = prefs.expandTools;
                      return LayoutBuilder(
                        builder: (context, constraints) {
                          return PinnedSessionHistoryColumnWidth(
                            availableWidth: constraints.maxWidth,
                            expandReasoning: expandReasoning,
                            expandTools: expandTools,
                            expandLatest: prefs.expandLatest,
                            child: BlocBuilder<AiHistorySeat, AiHistoryState>(
                              bloc: _seat,
                              // Skip totalMessageCount-only tip growth — thread listens to
                              // runtime. Rebuild for chrome / overlay / awaiting flips.
                              buildWhen: (p, c) => debugBuildWhen(
                                p,
                                c,
                                tag: 'session_chat_view',
                                changed: {
                                  'status': p.status != c.status,
                                  'hasOlder': p.hasOlder != c.hasOlder,
                                  'awaitingAssistant':
                                      p.awaitingAssistant !=
                                      c.awaitingAssistant,
                                  'isLoadingOlder':
                                      p.isLoadingOlder != c.isLoadingOlder,
                                  'softReloadError':
                                      p.softReloadError != c.softReloadError,
                                  'sessionId': p.sessionId != c.sessionId,
                                  'memberId': p.memberId != c.memberId,
                                  'subagentAttachmentEpoch':
                                      p.subagentAttachmentEpoch !=
                                      c.subagentAttachmentEpoch,
                                  'errorMessage':
                                      p.errorMessage != c.errorMessage,
                                },
                                enable: false,
                              ),
                              builder: (context, state) {
                                final historySeat = _seat;
                                if (historySeat == null) {
                                  return const SizedBox.shrink();
                                }
                                return ListenableBuilder(
                                  listenable: Listenable.merge([
                                    _subagentPreview,
                                    _userStoppedTurn,
                                  ]),
                                  builder: (context, _) {
                                    _subagentPreview.pruneToAvailable(
                                      historySeat.subagentAttachments.keys
                                          .toSet(),
                                    );
                                    final runningSubagentIds =
                                        prefs.autoOpenSubagentPreview
                                        ? _runningSubagentIds(
                                            historySeat,
                                            historyCap,
                                          )
                                        : const <String>[];
                                    final pendingAuto = _subagentPreview
                                        .computeAutoFollow(
                                          prefEnabled:
                                              prefs.autoOpenSubagentPreview,
                                          runningIds: runningSubagentIds,
                                          availableIds: runningSubagentIds
                                              .toSet(),
                                        );
                                    if (pendingAuto != null) {
                                      final id = pendingAuto;
                                      // Deferred: never notify inside build.
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) async {
                                            if (!mounted) return;
                                            final attachment = await historySeat
                                                .loadSubagentAttachment(id);
                                            if (!mounted) return;
                                            if (attachment == null) return;
                                            _subagentPreview.autoOpen(id);
                                          });
                                    }
                                    final stack = _subagentPreview.stack;
                                    final top = stack.isEmpty
                                        ? null
                                        : historySeat.subagentAttachments[stack
                                              .last];
                                    final topTitle = top?.title?.trim();
                                    final previewTitle = l10n
                                        .subagentPreviewTitleAgent(
                                          title:
                                              (topTitle != null &&
                                                  topTitle.isNotEmpty)
                                              ? topTitle
                                              : 'Agent',
                                        );

                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        RemoteActivityBuilder(
                                          builder: (context, remote) {
                                            final remoteBusy =
                                                remote.isBusy(
                                                  widget.session.sessionId,
                                                ) ||
                                                remote.isMemberBusy(
                                                  widget.session.sessionId,
                                                  _shellMemberId,
                                                );
                                            return SessionChatMessageArea(
                                              session: widget.session,
                                              workspace: widget.workspace,
                                              selectedMemberId:
                                                  selectedMemberId,
                                              shellMemberId: _shellMemberId,
                                              isSubmitting: _isSubmitting,
                                              userStoppedTurn:
                                                  _userStoppedTurn.value,
                                              state: state,
                                              historySeat: historySeat,
                                              top: top,
                                              previewTitle: previewTitle,
                                              subagentPreview: _subagentPreview,
                                              taskBoardController:
                                                  _taskBoardController,
                                              findVisible: _findVisible,
                                              highlightMessageId:
                                                  _locateHighlightId,
                                              visibleOwnerId: _visibleOwnerId,
                                              remoteBusy: remoteBusy,
                                              onLocateOutline: (e) => unawaited(
                                                _locateOutlineEntry(e),
                                              ),
                                              findController: _findController,
                                              findQueryController:
                                                  _findQueryController,
                                              findFocusNode: _findFocusNode,
                                              revealController:
                                                  _revealController,
                                              historyCap: historyCap,
                                              onRetry: () =>
                                                  _loadHistory(force: true),
                                              onRetryFailedMessage: (id) =>
                                                  unawaited(
                                                    _retryFailedMessage(id),
                                                  ),
                                              onRetrySend: _retrySend,
                                              onPickEditAttachments:
                                                  _pickEditAttachments,
                                              onCloseFind: _closeFind,
                                              onNavigateFind: _navigateFindTo,
                                              onFindRequested: _openFind,
                                              hasLoadedUserMessages: historySeat
                                                  .loadedMessages
                                                  .any(
                                                    (m) =>
                                                        m.role == AiRole.user,
                                                  ),
                                              onJumpToUserRequested: () =>
                                                  unawaited(
                                                    _openUserMessageJump(),
                                                  ),
                                            );
                                          },
                                        ),
                                        if (top == null)
                                          ListenableBuilder(
                                            listenable: Listenable.merge([
                                              _submitBusy,
                                              _userStoppedTurn,
                                              // Rebuild the compose card when an
                                              // edit transaction starts, moves
                                              // phase, or ends: Stop must stay
                                              // visible for the whole resend.
                                              context
                                                  .read<ChatCubit>()
                                                  .seatEditFor(
                                                    session.sessionId,
                                                  ),
                                            ]),
                                            builder: (context, _) {
                                              return RemoteActivityBuilder(
                                                builder: (context, remote) {
                                                  return _provideAcpRuntime(
                                                    SessionChatComposeSection(
                                                      session: session,
                                                      workspace:
                                                          widget.workspace,
                                                      selectedMemberId:
                                                          selectedMemberId,
                                                      shellMemberId:
                                                          _shellMemberId,
                                                      composeController:
                                                          _controller,
                                                      composeClip: _clip,
                                                      composeFocusNode:
                                                          _focusNode,
                                                      voiceController: _voice,
                                                      isSubmitting:
                                                          _isSubmitting,
                                                      workspaceRoot:
                                                          _workspaceRoot,
                                                      workspaceBundle:
                                                          _workspaceBundle,
                                                      launchError:
                                                          widget.launchError,
                                                      onRemapDeadTarget: widget
                                                          .onRemapDeadTarget,
                                                      onRetry: () => unawaited(
                                                        _retryLaunchOrLatestFailed(),
                                                      ),
                                                      sessionConnectInProgress:
                                                          widget
                                                              .sessionConnectInProgress,
                                                      isMailboxUnread: widget
                                                          .isMailboxUnread,
                                                      mailboxQueued:
                                                          _mailboxQueued,
                                                      mailboxQueuedSeats:
                                                          _mailboxQueuedSeats,
                                                      mailboxQueuedClearToken:
                                                          _mailboxQueuedClearToken,
                                                      onMailboxConsumed: (mailId) {
                                                        if (!mounted) return;
                                                        unawaited(
                                                          _seat
                                                              ?.refreshMailboxTimeline(),
                                                        );
                                                      },
                                                      onAttach: () => unawaited(
                                                        _attachFiles(),
                                                      ),
                                                      onPasteImage:
                                                          _pasteComposeImage,
                                                      routeActive:
                                                          widget.routeActive,
                                                      onSubmit:
                                                          _handleComposeSubmit,
                                                      userStoppedTurn:
                                                          _userStoppedTurn
                                                              .value,
                                                      onUserStoppedTurn:
                                                          _onUserStoppedTurn,
                                                      turnStarting:
                                                          _composeTurnStarting(
                                                            context
                                                                .read<
                                                                  ChatCubit
                                                                >(),
                                                          ),
                                                      acpRuntime:
                                                          widget.acpRuntime,
                                                      remoteBusyMemberId:
                                                          remoteBusyMemberId(
                                                            remote,
                                                            session.sessionId,
                                                          ),
                                                      editOperationInFlight:
                                                          context
                                                              .read<ChatCubit>()
                                                              .seatEditFor(
                                                                session
                                                                    .sessionId,
                                                              )
                                                              .isCancellable,
                                                    ),
                                                  );
                                                },
                                              );
                                            },
                                          ),
                                      ],
                                    );
                                  },
                                );
                              },
                            ),
                          );
                        },
                      );
                    },
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Subagent tool calls still in flight (newest-first), for auto-follow.
/// [computeAutoFollow] lazy-loads the selected id via [AiHistorySeat.loadSubagentAttachment].
List<String> _runningSubagentIds(AiHistorySeat seat, AiHistoryCapability? cap) {
  if (cap == null) return const [];
  final names = cap.subagentToolNames;
  final out = <String>[];
  final messages = seat.loadedMessages;
  for (var i = messages.length - 1; i >= 0; i--) {
    for (final part in messages[i].parts) {
      if (part is! AiToolCallPart) continue;
      if (part.status != AiToolCallStatus.incomplete) continue;
      if (!names.contains(part.toolName.trim().toLowerCase())) continue;
      final id = part.toolCallId.trim();
      if (id.isNotEmpty) out.add(id);
    }
  }
  return out;
}

/// Session port for a send replayed on an already-open history seat.
///
/// The session exists and [SessionChatView.onSubmit] connects on demand, so
/// both steps are no-ops. Only used as the restart fallback for journal rows
/// that have no recorded ports.
class _RecoveredSendSessionPort implements SendSessionPort {
  const _RecoveredSendSessionPort();

  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {}
}
