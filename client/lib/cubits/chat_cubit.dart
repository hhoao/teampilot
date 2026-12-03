import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'dart:async';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:collection/collection.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_alacritty/flutter_alacritty.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/failed_message_record.dart';
import '../models/session_activity.dart';
import '../models/session_list_entry.dart';
import '../models/workspace.dart';
import '../models/workspace_folder.dart';
import '../models/workspace_launch_context.dart';
import '../models/app_session.dart';
import '../models/member_presence.dart';
import '../models/member_instance.dart';
import '../services/chat/runtime/member_presence_service.dart';
import '../models/workspace_icon_picker_result.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../repositories/launch_profile_repository.dart';
import '../repositories/automation_repository.dart';
import '../repositories/session_repository.dart';
import '../services/workspace/workspace_icon_service.dart';
import '../services/workspace/workspace_icon_storage.dart';
import '../services/storage/home_storage.dart';
import '../services/chat/conversation/history/ai_history_loader.dart';
import '../services/chat/rewind/rewind_capability.dart';
import '../services/chat/rewind/rewind_fork_service.dart';
import '../services/chat/rewind/seat_branches.dart';
import '../services/chat/rewind/rewind_work_gate.dart';
import '../services/chat/rewind/seat_rewind_paths.dart';
import '../services/chat/rewind/seat_rewind_policy.dart';
import '../services/chat/rewind/seat_rewind_controller.dart';
import '../services/chat/rewind/edit/edit_operation.dart';
import '../services/chat/rewind/edit/edit_transport.dart';
import '../services/chat/rewind/edit/seat_edit_coordinator.dart';
import '../services/chat/rewind/seat_pty_checkpoint_tracker.dart';
import '../services/chat/rewind/seat_rewind_store.dart';
import '../services/chat/rewind/seat_runtime_resolver.dart';
import '../services/git/git_command_runner.dart';
import '../services/cli/git_on_path.dart';
import '../services/chat/runtime/session_activity_reduce.dart';
import '../services/chat/conversation/history/failed_message_store.dart';
import '../services/chat/session/session_lifecycle_service.dart';
import '../services/chat/launch/session/session_member_cli_locks.dart';
import '../services/remote/remote_cli_readiness.dart';
import '../services/chat/team_bus/artifacts/artifact_registry.dart';
import '../services/chat/team_bus/artifacts/artifact_transfer_service.dart';
import '../services/chat/team_bus/mcp/teammate_bus_mcp_gateway.dart';
import '../services/chat/team_bus/remote/remote_member_bus_setup.dart';
import '../services/event/event_publisher.dart';
import '../services/event/session_lifecycle_event.dart';
import 'package:teampilot_common/teampilot_common.dart';
import '../services/acp/acp_chat_strings.dart';
import '../services/agent_runtime/chat_agent_runtime_join.dart';
import '../services/agent_runtime/production_agent_runtime.dart';
import '../services/agent_status/agent_status_seat_lookup.dart';
import '../services/chat/conversation/prompt_delivery/prompt_delivery_coordinator.dart';
import 'agent_attention_cubit.dart';
import 'session/acp/acp_chat_runtime_cubit.dart';
import 'seat_lease_cubit.dart';
import '../services/chat/launch/launch_factory.dart';
import '../services/chat/launch/staging/session_connect_orchestrator.dart';
import '../services/chat/launch/connect/session_connect_job.dart';
import '../services/chat/launch/workspace/workspace_provision_coordinator.dart';
import '../services/install/install_job_registry.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../services/cli/preset_resolver.dart';
import '../services/terminal/terminal_session.dart';
import '../services/chat/conversation/approvals/ask_user_question_answer_service.dart';
import '../services/chat/conversation/approvals/exit_plan_mode_approval_service.dart';
import '../services/chat/runtime/pty/member_turn_interrupt_service.dart';
import '../services/chat/session/session_member_cli_resolver.dart';
import '../services/chat/send/send_channels.dart';
import '../services/chat/send/send_intent.dart';
import '../services/chat/send/send_journal.dart';
import '../services/chat/send/send_pipeline.dart';
import '../services/chat/send/send_ports.dart';
import '../services/chat/send/send_transaction.dart';
import '../services/chat/send/send_transaction_store.dart';
import '../services/chat/send/send_transcript_probe.dart';
import '../services/termux/termux_connection_gate.dart';
import '../services/terminal/terminal_theme_for_launch.dart';
import '../services/terminal/terminal_transport_factory.dart';
import '../services/chat/conversation/compose/compose_draft_cache.dart';
import '../services/chat/conversation/follow_up/follow_up_queue.dart';
import '../services/chat/conversation/follow_up/follow_up_queue_drainer.dart';
import '../pages/chat/history_continue_delivery.dart';
import '../pages/chat/operator_history_send.dart';
import '../pages/chat/session_chat_continue_seat.dart';
import '../pages/chat/session_history_review_submit.dart';
import '../utils/session/workspace_sessions.dart';
import '../widgets/workspace_icon_picker_dialog.dart';
import '../utils/logging/logger.dart';
import '../services/chat/launch/session_launch_retry.dart';
import '../services/chat/launch/connect/session_connect_settle.dart';
import '../services/chat/launch/connect/session_personal_shell.dart';
import 'chat_connect_state_mixin.dart';
import '../services/chat/session/session_data_store.dart';
import '../services/chat/launch/connect/chat_session_shell_factory.dart';
import '../services/chat/session/chat_tab_store.dart';
import '../services/chat/launch/connect/acp_launch_environment.dart';
import '../services/chat/launch/session_launch_service.dart';
import '../services/team_config/team_settings_commit_service.dart';
import '../services/chat/launch/session/tab_member_materializer.dart';
import '../services/chat/runtime/operator_delivery_in_flight.dart';
import '../services/chat/runtime/tab_session_runtime_coordinator.dart';
import '../services/chat/team_bus/tab_team_bus_coordinator.dart';
import 'layout_cubit.dart';
import 'member_presence_cubit.dart';
import 'chat_state.dart';
import '../services/chat/session/chat_tab.dart';
import '../services/chat/session/session_connect_request.dart';
import '../services/chat/session/session_create_request.dart';
import '../services/chat/session/session_open_request.dart';
import '../services/chat/session/session_open_status.dart';
import '../services/chat/session/session_workbench_view.dart';
import '../services/chat/session/session_continue_overrides_controller.dart';
import 'session/history_store.dart';
import 'session/session_phase.dart';
import 'session/session_pod.dart';

export 'chat_state.dart';
export '../services/chat/session/chat_tab_info.dart';
export '../services/chat/session/session_create_request.dart';
export '../services/chat/session/session_open_request.dart';
export '../services/chat/session/session_open_status.dart';
export '../services/chat/session/session_workbench_view.dart';

part 'chat_rewind_adapters.dart';

class ChatCubit extends Cubit<ChatState>
    with ChatConnectStateMixin
    implements
        SessionLaunchHost,
        SessionPersistedEventPort,
        WorkspaceSnapshotPatchPort,
        SeatRewindHost,
        PtyCheckpointHost {
  ChatCubit({
    required String Function() executableResolver,
    required HomeStorage storage,
    ProductionAgentRuntimeOwner? packageRuntimeOwner,
    AcpRuntimeFactory? acpRuntimeFactory,
    CliExecutableResolver? cliExecutableResolver,
    TerminalSessionFactory? terminalSessionFactory,
    PostFrameScheduler? postFrameScheduler,
    bool Function()? autoLaunchAllMembersOnConnect,
    String Function(AgentId tool)? discoveredAcpAdapterPath,
    Future<String?> Function(String targetId, String cliValue)?
    acpAdapterPathOverride,
    bool Function()? reclaimIdleTerminalsEnabled,
    int Function()? reclaimIdleTerminalAfterSeconds,
    SessionLifecycleService? lifecycleService,
    required AgentCapabilityCatalog cliToolRegistry,
    required AgentExecutionCapabilities executionCapabilities,
    SessionRepository? sessionRepository,
    TerminalTransportFactory? transportFactory,
    SshActiveProfileResolver? sshProfileResolver,
    SshProfileByIdResolver? sshProfileById,
    String Function()? sshDefaultWorkingDirectoryResolver,
    bool Function()? sshUseLoginShellResolver,
    RuntimeTarget Function()? defaultTargetResolver,
    int Function()? terminalScrollbackLinesResolver,
    RemoteMemberBusSetupPort? remoteBusSetup,
    SessionConnectOrchestrator? sessionConnect,
    TeammateBusMcpGateway? teammateBusMcpGateway,
    AgentStatusSeatLookup? agentStatusSeatLookup,
    AgentAttentionCubit? agentAttentionCubit,
    SeatLeaseCubit? seatLeaseCubit,
    AskUserAnswerPendingStore? askUserAnswerPendingStore,
    AskUserQuestionAnswerService? askUserQuestionAnswerService,
    GeneralPermissionRequestGate? generalPermissionGate,
    ExitPlanModeApprovalService? exitPlanApprovalService,
    InMemoryFollowUpQueueStore? followUpQueueStore,
    FollowUpQueueDrainer? followUpQueueDrainer,
    Future<TeamProfile?> Function(String teamId)? teamById,
    required AutomationRepository automationRepository,
    LayoutCubit? layoutCubit,
    RemoteCliReadinessService? remoteCliReadiness,
    InstallJobRegistry? installJobRegistry,
    bool Function()? termuxConnectedResolver,
    String Function()? termuxDisconnectedWorkOpsMessageResolver,
    RuntimeTarget Function()? termuxGateHomeResolver,
    PromptDeliveryCoordinator? Function()? promptDeliveries,
    this.seatEditWatchdog = const Duration(seconds: 30),
  }) : _remoteBusSetup = remoteBusSetup,
       _promptDeliveries = promptDeliveries,
       _remoteCliReadiness = remoteCliReadiness,
       _sessionConnect = sessionConnect,
       _installJobRegistry = installJobRegistry,
       _teamById = teamById,
       _teammateBusMcpGateway =
           teammateBusMcpGateway ?? TeammateBusMcpGateway(),
       _agentStatusSeatLookup =
           agentStatusSeatLookup ?? AgentStatusSeatLookup(),
       _agentAttentionCubit = agentAttentionCubit,
       _seatLeaseCubit = seatLeaseCubit,
       _askUserAnswerPendingStore = askUserAnswerPendingStore,
       _automationRepository = automationRepository,
       _layoutCubit = layoutCubit,
       _shellFactory = ChatSessionShellFactory(
         executableResolver: executableResolver,
         cliExecutableResolver: cliExecutableResolver,
         terminalSessionFactory: terminalSessionFactory,
         transportFactory: transportFactory,
         sshProfileResolver: sshProfileResolver,
         sshProfileById: sshProfileById,
         sshDefaultWorkingDirectoryResolver: sshDefaultWorkingDirectoryResolver,
         sshUseLoginShellResolver: sshUseLoginShellResolver,
         defaultTargetResolver: defaultTargetResolver,
         terminalScrollbackLinesResolver: terminalScrollbackLinesResolver,
         executionCapabilities: executionCapabilities,
         cliRegistry: cliToolRegistry,
       ),
       _postFrameScheduler = postFrameScheduler ?? _defaultPostFrameScheduler,
       _awaitPublicLaunchCompletion = postFrameScheduler == null,
       _autoLaunchAllMembersOnConnect = autoLaunchAllMembersOnConnect,
       _discoveredAcpAdapterPath = discoveredAcpAdapterPath,
       _acpAdapterPathOverride = acpAdapterPathOverride,
       _reclaimIdleTerminalsEnabled = reclaimIdleTerminalsEnabled,
       _reclaimIdleTerminalAfterSeconds = reclaimIdleTerminalAfterSeconds,
       _lifecycle =
           lifecycleService ??
           SessionLifecycleService(
             storage: storage,
             cliToolRegistry: cliToolRegistry,
           ),
       _executionCapabilities = executionCapabilities,
       _storage = storage,
       _packageRuntimeOwner = packageRuntimeOwner,
       _acpRuntimeFactory = acpRuntimeFactory,
       _tabStore = ChatTabStore(storage: storage),
       _dataStore = SessionDataStore(storage: storage),
       _sessionRepository = sessionRepository,
       _followUpQueue = followUpQueueStore ?? InMemoryFollowUpQueueStore(),
       _termuxConnectedResolver = termuxConnectedResolver,
       _termuxDisconnectedWorkOpsMessageResolver =
           termuxDisconnectedWorkOpsMessageResolver,
       _termuxGateHomeResolver = termuxGateHomeResolver,
       super(const ChatState()) {
    // Install the home-swap eviction listener eagerly (a lazy `late final`
    // initializer would only run at first read, i.e. close()).
    _rewindPlaneSub = _storage.changes.listen((_) => clearRewindCaches());
    _exitPlanApproval =
        exitPlanApprovalService ?? ExitPlanModeApprovalService();
    _askUserAnswer =
        askUserQuestionAnswerService ??
        AskUserQuestionAnswerService(
          registry: cliToolRegistry.executionCapabilities,
          store: askUserAnswerPendingStore,
          generalPermissionGate: generalPermissionGate,
        );
    _followUpDrainer =
        followUpQueueDrainer ??
        FollowUpQueueDrainer(
          store: _followUpQueue,
          deliver: (seat, content) => _deliverFollowUpAtSeat(seat, content),
        );
    _rewindGate.onHistoryChanged = _publishRewindHistory;
    final attention = _agentAttentionCubit;
    if (attention != null) {
      var previous = attention.state;
      _agentAttentionSub = attention.stream.listen((next) {
        final prior = previous;
        previous = next;
        if (isClosed) return;
        // Same-attention hook refreshes still emit (updatedAt). A .then per
        // emit grows Flutter's async stack for the cubit's lifetime.
        if (prior.sameSeatAttentionAs(next)) return;
        _capturePtyTurnBaselines(prior, next);
        _attentionJobsEnqueued++;
        final run = _attentionChain ?? Future<void>.value();
        late final Future<void> job;
        job = run
            .catchError((Object _, StackTrace _) {})
            .then((_) async {
              if (isClosed) return;
              await _endMemberTurnsForNewlyDoneSeats(prior, next);
              if (!isClosed) _updateSessionActivities();
            })
            .whenComplete(() {
              if (identical(_attentionChain, job)) {
                _attentionChain = null;
              }
            });
        _attentionChain = job;
      });
    }
  }

  /// Fired when History should drop cache / reload (disconnect or switch back).
  void Function(String sessionId)? onSessionHistoryStale;

  /// Fired after a session row is created locally.
  ///
  /// Desktop publishes it through the session authority; the mobile client
  /// sends a `session.create` intent. Remote adoption and `session.list`
  /// application never call this (they must not echo back).
  void Function(AppSession session)? onSessionCreated;

  /// Fired after a local session row is deleted. Desktop broadcasts
  /// `session.list{removed}`; the mobile client sends `session.remove`.
  void Function(String workspaceId, String sessionId)? onSessionRemoved;

  /// Test stand-in for [SeatRewindStore.commitTurn] so cubit tests do not
  /// shell out to git. Production leaves this null and builds the store.
  @visibleForTesting
  Future<RewindCheckpoint> Function({
    required String gitDir,
    required String workTree,
    required SeatRewindTarget target,
    required String messageId,
    required String userMessageId,
    required String? nativeSessionId,
  })?
  debugCommitPtyTurn;

  /// Test stand-in for the send step of [editSeatTurn] so cubit tests do not
  /// have to drive a real terminal.
  @visibleForTesting
  Future<HistoryContinueSubmitResult> Function({
    required String sessionId,
    required String memberId,
    required String message,
  })?
  debugDeliverEditedMessage;

  /// Sessions whose rewind guard must see a latched turn even after the
  /// activity projection recomputes from seat state. Tests that mark a turn
  /// in flight synthetically use this; production leaves it empty.
  @visibleForTesting
  final Set<String> debugForcedTurnInFlight = <String>{};

  /// Optimistic edit transactions, one per session, owned by the cubit so the
  /// phase, pending bubble, and draft survive a chat-area rebuild caused by the
  /// restore's reconnect.
  final Map<String, SeatEditCoordinator> _seatEdits = {};

  /// Test seam: widget tests can use [Duration.zero] to avoid a pending timer.
  final Duration seatEditWatchdog;

  /// Resolves the delegated executor for one seat. Installed when this process
  /// is a session-protocol client; null keeps every edit local.
  SeatEditTransport? Function({
    required String sessionId,
    required String memberId,
  })?
  seatEditTransportFor;

  SeatEditCoordinator seatEditFor(String sessionId) => _seatEdits.putIfAbsent(
    sessionId,
    () => SeatEditCoordinator(
      sessionId: sessionId,
      run: _runSeatEdit,
      watchdog: seatEditWatchdog,
      transportFor: (memberId) =>
          seatEditTransportFor?.call(sessionId: sessionId, memberId: memberId),
    ),
  );

  /// Clears the optimistic bubble once the runtime publishes the new prompt.
  void clearSeatEdit(String sessionId) => _seatEdits[sessionId]?.markLanded();

  final _operatorMailboxQueued =
      StreamController<OperatorMailboxQueuedEvent>.broadcast();
  Stream<OperatorMailboxQueuedEvent> get operatorMailboxQueued =>
      _operatorMailboxQueued.stream;

  /// Fired when a session tab is torn down so History can dispose its seats.
  void Function(String sessionId)? onHistorySeatsDispose;

  /// Session transcript scroll anchors (sessionId → pixel offset), used to
  /// restore a chat transcript's reading position when its host remounts
  /// (e.g. a tab moving between workbench split groups remounts the
  /// ChatWorkbench; domain state lives in cubits/registries, only the scroll
  /// position is lost).
  ///
  /// Deliberately a plain mutable map on the cubit and not part of
  /// [ChatState]: this is view-transient restore data owned by the transcript
  /// widget (write-on-dispose / read-on-init). Routing it through bloc state
  /// would emit a full chat-UI rebuild on every position save for no
  /// observable benefit. Memory only — never persisted to disk.
  final Map<String, double> sessionScrollAnchors = {};

  /// Domain → workbench-bar handshake: fired after a new session tab surfaces
  /// so the bar can be fed (wired to [WorkbenchChatBridge.onSessionTabOpened]
  /// by the app shell after construction).
  void Function(
    String workspaceId,
    String sessionId, {
    bool preview,
    bool activate,
  })?
  onSessionTabOpened;

  /// Domain → bar port: routes session closes, landing, and workspace closes
  /// through the workbench bar. Wired to the [WorkbenchChatBridge] by the app
  /// shell after construction (null until then — the domain falls back to a
  /// direct teardown).
  ChatWorkbenchPort? _workbenchPort;
  set workbenchPort(ChatWorkbenchPort? value) => _workbenchPort = value;

  final RemoteMemberBusSetupPort? _remoteBusSetup;
  final RemoteCliReadinessService? _remoteCliReadiness;
  final InstallJobRegistry? _installJobRegistry;
  final SessionConnectOrchestrator? _sessionConnect;

  /// User-driven remote CLI locate/install (Machines panel + landing gate).
  RemoteCliReadinessService? get remoteCliReadiness => _remoteCliReadiness;
  final Future<TeamProfile?> Function(String teamId)? _teamById;
  final bool Function()? _termuxConnectedResolver;
  final String Function()? _termuxDisconnectedWorkOpsMessageResolver;
  final RuntimeTarget Function()? _termuxGateHomeResolver;
  final PromptDeliveryCoordinator? Function()? _promptDeliveries;
  String? Function(AppSession session)? _teamGenerationTokenIssuer;
  final TeammateBusMcpGateway _teammateBusMcpGateway;
  final AgentStatusSeatLookup _agentStatusSeatLookup;
  final AgentAttentionCubit? _agentAttentionCubit;
  final SeatLeaseCubit? _seatLeaseCubit;
  final AskUserAnswerPendingStore? _askUserAnswerPendingStore;
  StreamSubscription<AgentAttentionState>? _agentAttentionSub;
  final AutomationRepository _automationRepository;
  final LayoutCubit? _layoutCubit;
  final InMemoryFollowUpQueueStore _followUpQueue;
  late final FollowUpQueueDrainer _followUpDrainer;
  VoidCallback? _onAutomationsChanged;
  SessionConnectOrchestrator? _defaultSessionConnect;

  InMemoryFollowUpQueueStore get followUpQueue => _followUpQueue;

  void bindAutomationsChangeNotifier(VoidCallback listener) {
    _onAutomationsChanged = listener;
  }

  void _notifyAutomationsChanged() => _onAutomationsChanged?.call();

  String? _termuxWorkOpsBlockFor(RuntimeTarget target) {
    final connected = _termuxConnectedResolver?.call();
    final message = _termuxDisconnectedWorkOpsMessageResolver?.call();
    final home = _termuxGateHomeResolver?.call();
    if (connected == null || message == null || home == null) return null;
    return termuxWorkOpsBlockMessage(
      target: target,
      home: home,
      termuxConnected: connected,
      message: message,
    );
  }

  final ChatTabStore _tabStore;
  final SessionDataStore _dataStore;

  /// In-flight session-document hydrations keyed by session id. Restored open
  /// tabs and an activating History view hydrate the same document; coalesce so
  /// each `session.json` is read once.
  final Map<String, Future<AppSession?>> _documentHydrationInFlight = {};

  /// Per-session [SessionPod] values, keyed by session id. The launch/connect
  /// lifecycle (Task 6) drives `phase`; the workbench overlay derives from the
  /// active pod instead of global connecting sentinels.
  final Map<String, SessionPod> _pods = {};

  /// Signals pod creation/removal. Views resolve `podRuntime(...)` during
  /// build; a pod created after that build must still reach them, and pod
  /// state changes no longer emit ChatState, so this registry is the only
  /// notification for the null → non-null transition.
  final _PodRegistry _podRegistry = _PodRegistry();
  Listenable get podRegistry => _podRegistry;

  /// Pre-session materialization (the former `'pending'` connect): no real pod
  /// exists yet, but a connect is in flight so concurrent connects must wait.
  bool _materializingInFlight = false;

  /// Wired post-bootstrap (the AiHistoryLoader is built after ChatCubit). When
  /// set, pods own a [HistoryStore]; consumers fall back to the global cubit
  /// until then.
  AiHistoryLoader? historyLoader;

  /// One instance per cubit so overlapping rewind/fork on the same gitDir
  /// are rejected by [RewindForkService], and so an in-flight snapshot is
  /// visible to rewind, fork, and [SeatRewindStore.commitTurn].
  late final RewindWorkGate _rewindGate = RewindWorkGate();
  late final RewindForkService _rewindFork = RewindForkService(
    gate: _rewindGate,
  );
  bool? _gitOnPath;

  late final SeatRuntimeResolver _seatRuntimeResolver = SeatRuntimeResolver(
    resolve: (target) => _lifecycle.resolveWorkContextForTargetId(target.id),
  );

  late final RewindCapabilityCache _rewindCapability = RewindCapabilityCache(
    runnerFor: (ctx) => gitCommandRunnerForContext(
      ctx,
      gitExecutable: configuredGitExecutable?.call(),
    ),
  );

  RuntimeTarget _workTargetForRewind(AppSession session, String? memberId) =>
      _lifecycle.launchWorkTarget(
        _launchService.launchContextFor(session),
        memberId: session.isSimple ? null : memberId,
      );

  /// Synchronous local fallback keeps checkpoints and existing tests working:
  /// `evaluate` can run before [SessionHistoryRewindHost] primes the async
  /// caches, so a local seat reads the home context + `gitOnPath` directly.
  late final SeatRewindPolicy _rewindPolicy = SeatRewindPolicy(
    workTargetFor: _workTargetForRewind,
    contextFor: (target) =>
        _seatRuntimeResolver.peek(target.id) ??
        (target.kind == RuntimeKind.local ? _storage.context : null),
    capabilityFor: (target) =>
        _rewindCapability.peek(target.id) ??
        (target.kind == RuntimeKind.local
            ? RewindCapability(available: _gitAvailableForRewind())
            : RewindCapability.unavailable),
  );

  late final SeatRewindController _rewindController = SeatRewindController(
    host: this,
    policy: _rewindPolicy,
    forkService: _rewindFork,
    gate: _rewindGate,
  );

  late final SeatPtyCheckpointTracker _ptyCheckpoints =
      SeatPtyCheckpointTracker(
        host: this,
        policy: _rewindPolicy,
        gate: _rewindGate,
      );

  /// Test override for [gitOnPath]. Skips the process probe so the
  /// no-git branch of [rewindActionsAllowed] is testable on any host.
  @visibleForTesting
  bool? debugGitOnPath;

  bool _gitAvailableForRewind() =>
      debugGitOnPath ?? (_gitOnPath ??= gitOnPath());

  /// Pre-resolves the work context + git capability so the synchronous policy
  /// can read them. Call from the rewind host before `rewindActionsAllowed`.
  Future<void> prepareRewindFor(AppSession session, String memberId) async {
    final target = _workTargetForRewind(session, memberId);
    try {
      final ctx = await _seatRuntimeResolver.forTarget(target);
      await _rewindCapability.forContext(ctx);
    } catch (_) {
      // A transient git/SSH failure must not leave a sticky failed future in
      // the caches: invalidate so the next prime retries the probe.
      _seatRuntimeResolver.invalidate(target.id);
      _rewindCapability.invalidate(target.id);
      rethrow;
    }
  }

  /// Listens for home-plane swaps and evicts the per-plane rewind caches so a
  /// reconnect never reuses a work context or git capability resolved against
  /// the previous plane. Installed in the constructor body (so it is live for
  /// the whole life of this cubit, not lazily on first read) and canceled in
  /// [close].
  late final StreamSubscription<StoragePlaneChange> _rewindPlaneSub;

  /// Clears the cached work-plane contexts and git capabilities. Called by the
  /// home-plane swap subscription and exposed for tests.
  @visibleForTesting
  void clearRewindCaches() {
    _seatRuntimeResolver.clear();
    _rewindCapability.clear();
  }

  Future<void>? _attentionChain;
  int _attentionJobsEnqueued = 0;

  /// How many attention-turn jobs were queued. Hook refreshes that do not
  /// change seat attention must not increment this.
  @visibleForTesting
  int get debugAttentionJobsEnqueued => _attentionJobsEnqueued;

  static const _continueOverridesController =
      SessionContinueOverridesController();
  final Map<String, Future<void>> _sessionHydrationByWorkspace = {};
  late final SessionLaunchService _launchService = buildSessionLaunchService(
    host: this,
    storage: _storage,
    packageRuntimeOwner: _packageRuntimeOwner,
    acpRuntimeFactory: _acpRuntimeFactory,
    termuxWorkOpsBlockFor: _termuxWorkOpsBlockFor,
    onSessionTabOpened: _forwardSessionTabOpened,
    rewindGate: _rewindGate,
    rewindPolicy: _rewindPolicy,
    terminalResources: cliRegistry.hostEnvironment.terminalResources,
  );

  /// Forwards to [onSessionTabOpened], resolved at call time so wiring set by
  /// the app shell after construction is always observed (the launch service is
  /// built lazily on first session open).
  void _forwardSessionTabOpened(
    String workspaceId,
    String sessionId, {
    bool preview = false,
    bool activate = true,
  }) {
    onSessionTabOpened?.call(
      workspaceId,
      sessionId,
      preview: preview,
      activate: activate,
    );
  }

  late final OperatorDeliveryInFlight _operatorDeliveryInFlight =
      OperatorDeliveryInFlight(
        onChanged: () {
          if (!isClosed) _updateSessionActivities();
        },
      );
  final _forcedDisposition = <String, SessionTurnDisposition>{};
  late final TabSessionRuntimeCoordinator _sessionRuntime =
      TabSessionRuntimeCoordinator(
        tabStore: _tabStore,
        shellFactory: _shellFactory,
        activeTeam: () => _activeTeam,
        isClosed: () => isClosed,
        globalPresets: () => _lifecycle.globalPresets,
        activeSessionId: () => activeTab?.sessionId,
        presence: () => _presenceCubit?.state.presence ?? const {},
        sessionBusyFromAttention: (sessionId) {
          final attention = _agentAttentionCubit;
          if (attention == null) return false;
          final tab = _tabStore.getOpenTabBySessionId(sessionId);
          final bus = tab?.teamBus;
          // Why: WaitEntered clears hook working, but a late PreToolUse can
          // re-stamp attention while the member is still bus-parked.
          // ACP cubits own their turn via inTurn/pendingClient. Cursor hooks
          // (afterAgentResponse, postToolUse) still POST working after
          // session/prompt returns, and there is no PTY-quiet fallback, so a
          // leftover stamp would pin History 运行中 for 30 minutes.
          return attention.state.sessionIsAgentActive(
            sessionId,
            includeMember: (id) {
              if (bus != null && bus.isWaitingForMessage(id)) return false;
              final cubit = tab?.acpRuntimeForSeatMember(id);
              if (cubit != null &&
                  !cubit.state.inTurn &&
                  cubit.state.pendingClient == null) {
                return false;
              }
              return true;
            },
          );
        },
        sessionBusyFromDeliveryInFlight: (sessionId) =>
            _operatorDeliveryInFlight.isInFlight(sessionId),
        seatHasActiveLeases: (sessionId, memberId) =>
            _seatLeaseCubit?.state.seatHasLeases(
              sessionId: sessionId,
              memberId: memberId,
            ) ??
            false,
        onAfterIdleWatchTick: () => unawaited(_onIdleWatchTick()),
        onAfterTurnLatched: _onOperatorTurnLatched,
        onUserActivity: _launchService.touchOnUserActivity,
        onAfterTurnStarted: _onShellTurnStarted,
        onBeforeTurnEnded: _checkpointPtyTurn,
        onAfterTurnEnded: _onTurnEnded,
        memberCli: (tab, memberId) {
          final session = tab.persistedSession;
          if (session == null) return null;
          return SessionMemberCliResolver.resolve(
            persistedSession: session,
            team: _activeTeam,
            memberId: memberId,
            cliForMember: (team, id, {globalPresets = const []}) =>
                memberLaunchCli(
                  team: team,
                  member:
                      _rosterMemberFor(team, id) ??
                      TeamMemberConfig(id: id, name: id),
                  globalPresets: globalPresets,
                ),
            globalPresets: _lifecycle.globalPresets,
          );
        },
        reclaimEnabled: () => _reclaimIdleTerminalsEnabled?.call() ?? false,
        reclaimIdleAfterSeconds: () =>
            _reclaimIdleTerminalAfterSeconds?.call() ?? 180,
        onReclaimMember: _launchService.discardMemberTerminal,
        onReclaimAcpSeat: _launchService.discardAcpSeat,
        onReclaimPersonalAcp: _launchService.discardPersonalAcpRuntime,
        acpIdleAfterSeconds: () =>
            (_reclaimIdleTerminalAfterSeconds?.call() ?? 180) * 2,
        isSessionPinned: (sessionId) {
          for (final s in state.sessions) {
            if (s.sessionId == sessionId) return s.pinned;
          }
          return false;
        },
        promptDeliveries: ChatAgentRuntimeJoin.ensure(
          mcpGateway: _teammateBusMcpGateway,
          seats: _agentStatusSeatLookup,
          lifecycle: _lifecycle,
          tabStore: _tabStore,
          executionCapabilities: _executionCapabilities,
          promptDeliveries: _promptDeliveries?.call(),
        ),
      );
  late final MemberTurnInterruptService _turnInterrupt =
      MemberTurnInterruptService(
        cliToolRegistry: _executionCapabilities,
        abortMemberInject: _sessionRuntime.abortMemberInject,
      );
  late final AskUserQuestionAnswerService _askUserAnswer;
  late final ExitPlanModeApprovalService _exitPlanApproval;
  late final TabMemberMaterializer _memberMaterializer = TabMemberMaterializer(
    runtime: _sessionRuntime,
    tabStore: _tabStore,
    connector: _launchService,
    activeTeam: () => _activeTeam,
    isClosed: () => isClosed,
    isMixedBusRegistered: _teammateBusMcpGateway.isSessionRegistered,
    isMemberConnectOwnedElsewhere: _launchService.isMemberConnectOwnedElsewhere,
    isDirectPtyLifecycleReady: _launchService.isMemberDirectPtyLifecycleReady,
  );
  late final TabTeamBusCoordinator _teamBus = TabTeamBusCoordinator(
    storage: _storage,
    gateway: _teammateBusMcpGateway,
    tabStore: _tabStore,
    materializer: _memberMaterializer,
    globalPresets: () => _lifecycle.globalPresets,
    onAfterTurnLatched: _onOperatorTurnLatched,
    onMemberWaitEntered: _onMemberWaitEntered,
    artifactServiceFactory: _buildArtifactService,
    executionCapabilities: _executionCapabilities,
    launchWorkTarget: (session, {String? memberId}) =>
        _lifecycle.launchWorkTarget(
          _launchService.launchContextFor(session),
          memberId: memberId,
        ),
    memberWorkDirs: (session, memberId) => _lifecycle.memberWorkDirs(
      _launchService.launchContextFor(session),
      memberId,
    ),
    sshProfileById: _shellFactory.profileById,
  );

  /// P3d: a per-session cross-machine artifact transfer service. The registry is
  /// session-scoped (one per bus install), so published handles live only as
  /// long as the session. Resolvers reuse the launch path's member→target and
  /// work-context seams so publisher/fetcher bytes move on the right machines.
  ArtifactTransferService _buildArtifactService(AppSession session) {
    return ArtifactTransferService(
      registry: ArtifactRegistry(),
      resolveFs: (targetId) async =>
          (await _lifecycle.resolveWorkContextForTargetId(targetId)).filesystem,
      targetForMember: (memberId) {
        final workspace = state.workspaces
            .where((w) => w.workspaceId == session.workspaceId)
            .firstOrNull;
        return _lifecycle
            .launchWorkTarget(
              WorkspaceLaunchContext(
                session: session,
                workspace:
                    workspace ??
                    Workspace(
                      workspaceId: session.workspaceId,
                      folders: session.folders,
                      createdAt: 0,
                    ),
                usesPosixPaths: _storage.usesPosixPaths,
              ),
              memberId: memberId,
            )
            .id;
      },
      inboxDirFor: (memberId) {
        final workspace = state.workspaces
            .where((w) => w.workspaceId == session.workspaceId)
            .firstOrNull;
        final ctx = WorkspaceLaunchContext(
          session: session,
          workspace:
              workspace ??
              Workspace(
                workspaceId: session.workspaceId,
                folders: session.folders,
                createdAt: 0,
              ),
          usesPosixPaths: _storage.usesPosixPaths,
        );
        final cwd = _lifecycle.memberWorkDirs(ctx, memberId).workingDirectory;
        return cwd.isEmpty ? '.teampilot-inbox' : '$cwd/.teampilot-inbox';
      },
    );
  }

  MemberPresenceCubit? _presenceCubit;
  TeamProfile? _activeTeam;
  final ChatSessionShellFactory _shellFactory;
  final PostFrameScheduler _postFrameScheduler;
  final bool _awaitPublicLaunchCompletion;
  final bool Function()? _autoLaunchAllMembersOnConnect;
  final String Function(AgentId tool)? _discoveredAcpAdapterPath;
  final Future<String?> Function(String targetId, String cliValue)?
  _acpAdapterPathOverride;
  final bool Function()? _reclaimIdleTerminalsEnabled;
  final int Function()? _reclaimIdleTerminalAfterSeconds;
  final SessionLifecycleService _lifecycle;
  final AgentExecutionCapabilities _executionCapabilities;
  final HomeStorage _storage;
  final ProductionAgentRuntimeOwner? _packageRuntimeOwner;

  /// Test seam: skip the process-backed ACP runtime (see [SessionLaunchService]).
  final AcpRuntimeFactory? _acpRuntimeFactory;
  final SessionRepository? _sessionRepository;

  @override
  ChatTabStore get tabStore => _tabStore;

  @override
  void onTabRunningChanged() => _pushPresenceTarget();

  // ===== SessionPod registry =====

  /// Runtime pod for [sessionId], or null when none exists yet.
  @override
  SessionPod? podRuntime(String sessionId) => _pods[sessionId.trim()];

  /// Seeds an idle runtime pod for [sessionId] if absent and returns it.
  /// The pod is a [ChangeNotifier] — consumers listen directly; no global emit.
  @override
  SessionPod ensurePodRuntime(String sessionId, {String? workspaceId}) {
    final sid = sessionId.trim();
    final existing = _pods[sid];
    if (existing != null) return existing;
    final tab = _tabStore.getOpenTabBySessionId(sid);
    final loader = historyLoader;
    final pod = SessionPod(
      sessionId: sid,
      workspaceId: workspaceId ?? tab?.workspaceId ?? '',
      history: loader == null
          ? null
          : HistoryStore(
              loader: loader,
              loadMailboxRecords: (s, m) async {
                final bus = _tabStore.getOpenTabBySessionId(s)?.teamBus;
                if (bus == null) return const [];
                return bus.memberMailRecords(m);
              },
            ),
      journal: SendJournal(
        fs: _storage.fs,
        rootPath: _storage.appDataRoot,
        locks: _storage.locks.pool('send-journal'),
      ),
    );
    _pods[sid] = pod;
    _podRegistry.bump();
    return pod;
  }

  /// Observable state of the pod for [sessionId], or null.
  SessionPodState? podFor(String sessionId) => _pods[sessionId.trim()]?.state;

  /// Observable state of the active session's pod (foreground tab), or null.
  SessionPodState? get activePod {
    final id = activeTab?.sessionId;
    if (id == null || id.isEmpty) return null;
    return _pods[id]?.state;
  }

  // ===== Send pipeline =====

  /// Owned by the cubit (spec §发送管线): entries call [beginSend] and never
  /// construct a pipeline themselves.
  final SendPipeline _sendPipeline = SendPipeline();

  /// Ports captured at send time, keyed by transaction id.
  ///
  /// A retry reuses the original send's ports (a landing retry keeps its
  /// idempotent create/open port instead of the history fallback). The entry
  /// is dropped as soon as the row leaves the store.
  final Map<String, SendPorts> _sendPorts = <String, SendPorts>{};

  /// Records the intent and starts the pipeline without awaiting it, so the
  /// caller can return to its synchronous stack (e.g. staging a tab) with the
  /// transaction already in the pod store.
  SendTransaction beginSend(
    SendIntent intent,
    SendPorts ports, {
    String? id,
  }) {
    final sessionId = intent.sessionId.trim();
    final pod = ensurePodRuntime(sessionId, workspaceId: intent.workspaceId);
    final store = pod.sendStore;
    if (store == null) {
      throw StateError('SendJournal is not wired for session $sessionId');
    }
    final existing = id == null ? null : store.state.byId(id.trim());
    final tx = store.begin(intent, id: id);
    _sendPorts[tx.id] = ports;
    // A caller-supplied id may name a row restored from the journal; those
    // resume through retrySend instead of starting a second pipeline.
    if (existing == null) {
      _runSend(pod, store, tx, ports);
    }
    return tx;
  }

  /// Marks the pod as launching, runs the pipeline, and reflects a failed
  /// outcome on the pod once the pipeline settles.
  void _runSend(
    SessionPod pod,
    SendTransactionStore store,
    SendTransaction tx,
    SendPorts ports,
  ) {
    // Only a landing send launches the session; a history/automation send on
    // an open seat must not flip the pod back to provisioning/error.
    final launching =
        tx.intent.origin == SendOrigin.landing ||
        tx.intent.origin == SendOrigin.selection;
    if (launching) {
      pod.update((p) {
        p.setPhase(SessionPhase.provisioning);
        p.setLaunchError(null);
      });
    }
    unawaited(
      _sendPipeline.run(tx, store, ports).then((_) {
        final row = store.state.byId(tx.id);
        if (row == null) _sendPorts.remove(tx.id);
        if (!launching || row == null || row.phase != SendPhase.failed) return;
        pod.update((p) {
          p.setPhase(SessionPhase.error);
          p.setLaunchError(row.failure?.raw ?? row.failure?.code.name);
        });
      }),
    );
  }

  void cancelSend(String sessionId, String id) {
    final pod = podRuntime(sessionId);
    final store = pod?.sendStore;
    if (pod != null && store != null) {
      _sendPipeline.cancel(id, store);
      _sendPorts.remove(id);
    }
    if (pod != null &&
        pod.state.sends.isEmpty &&
        pod.state.phase == SessionPhase.provisioning) {
      pod.update((p) => p.setPhase(SessionPhase.idle));
    }
  }

  /// Re-arms a failed transaction and re-runs it with its original ports.
  ///
  /// [ports] is the restart fallback: a row recovered from the journal has no
  /// recorded ports, so the caller supplies freshly built ones. A row without
  /// either cannot be retried.
  void retrySend(String sessionId, String id, {SendPorts? ports}) {
    final pod = podRuntime(sessionId);
    final store = pod?.sendStore;
    if (pod == null || store == null) return;
    final current = store.state.byId(id);
    if (current == null || current.phase != SendPhase.failed) return;
    final resolved = _sendPorts[id] ?? ports;
    if (resolved == null) return;
    _sendPorts[id] = resolved;
    store.retry(id);
    final tx = store.state.byId(id);
    if (tx == null) return;
    _runSend(pod, store, tx, resolved);
  }

  void dismissSend(String sessionId, String id) {
    _sendPorts.remove(id);
    podRuntime(sessionId)?.sendStore?.remove(id);
  }

  /// Transaction ids for [sessionId] whose pipeline is still owned by this
  /// process (they have registered ports). Journal-restored rows have none.
  Set<String> liveSendIds(String sessionId) {
    final store = podRuntime(sessionId)?.sendStore;
    if (store == null) return const {};
    return {
      for (final tx in store.state.transactions)
        if (_sendPorts.containsKey(tx.id)) tx.id,
    };
  }

  /// Completes once the transaction leaves `submitted`/`launching`/
  /// `delivering`: `accepted`, `failed`, `landed`, or `cancelled`.
  ///
  /// Entries use this to report delivery outcome without waiting for the
  /// transcript to prove the turn landed.
  Future<SendPhase> awaitSendAccepted(String sessionId, String id) {
    final pod = podRuntime(sessionId);
    final store = pod?.sendStore;
    if (pod == null || store == null) {
      return Future.value(SendPhase.failed);
    }
    final completer = Completer<SendPhase>();
    void check() {
      final row = store.state.byId(id);
      if (row == null) {
        if (!completer.isCompleted) completer.complete(SendPhase.cancelled);
        return;
      }
      if ((row.phase == SendPhase.accepted ||
              row.phase == SendPhase.failed ||
              row.phase == SendPhase.landed ||
              row.phase == SendPhase.cancelled) &&
          !completer.isCompleted) {
        completer.complete(row.phase);
      }
    }

    pod.addListener(check);
    check();
    return completer.future.whenComplete(() => pod.removeListener(check));
  }

  Future<SendPhase> awaitSendSettled(String sessionId, String id) {
    final pod = podRuntime(sessionId);
    final store = pod?.sendStore;
    if (pod == null || store == null) {
      return Future.value(SendPhase.failed);
    }
    final current = store.state.byId(id);
    if (current == null) return Future.value(SendPhase.landed);
    if (current.phase == SendPhase.failed) {
      return Future.value(SendPhase.failed);
    }
    final completer = Completer<SendPhase>();
    void check() {
      final row = store.state.byId(id);
      if (row == null) {
        if (!completer.isCompleted) completer.complete(SendPhase.landed);
        return;
      }
      if (row.phase == SendPhase.failed && !completer.isCompleted) {
        completer.complete(SendPhase.failed);
      }
    }

    pod.addListener(check);
    check();
    return completer.future.whenComplete(() => pod.removeListener(check));
  }

  // ===== History seed routing (pod store first, global cubit fallback) =====

  /// Fallback sinks wired to AiHistoryCubit post-bootstrap, used only when a
  /// pod has no HistoryStore yet.
  void Function(String sessionId, String memberId, String text)?
  onSeedHistoryPending;
  void Function(String sessionId, String text)? onCancelSeedHistoryPending;

  /// Publishes the landing first prompt so Chat can paint the user bubble
  /// before the seat exists (connect / first delivery window).
  ///
  /// UI-only: nothing is persisted or seeded into the history store. The
  /// bubble disappears once [clearPendingLandingPrompt] runs (the real turn
  /// lives in the seat runtime by then) or as soon as the runtime owns a user
  /// turn with the same text.
  void beginPendingLandingPrompt({
    required String sessionId,
    required String text,
  }) {
    if (isClosed) return;
    final id = sessionId.trim();
    final trimmed = text.trim();
    if (id.isEmpty || trimmed.isEmpty) return;
    if (state.pendingLandingPrompts[id] == trimmed) return;
    emit(
      state.copyWith(
        pendingLandingPrompts: {...state.pendingLandingPrompts, id: trimmed},
      ),
    );
  }

  /// Drops the transient landing bubble (success, failure, or cancel).
  void clearPendingLandingPrompt(String sessionId) {
    if (isClosed) return;
    final id = sessionId.trim();
    if (id.isEmpty || !state.pendingLandingPrompts.containsKey(id)) return;
    final next = {...state.pendingLandingPrompts}..remove(id);
    emit(state.copyWith(pendingLandingPrompts: next));
  }

  /// Seeds an optimistic user bubble on the pod's HistoryStore (or the global
  /// cubit as fallback) so Chat shows the user turn before connect/deliver.
  void seedHistoryPending({
    required String sessionId,
    required String memberId,
    required String text,
  }) {
    final store = podRuntime(sessionId)?.history;
    if (store != null) {
      store.seedPendingUser(
        sessionId: sessionId,
        memberId: memberId,
        text: text,
      );
      return;
    }
    onSeedHistoryPending?.call(sessionId, memberId, text);
  }

  /// Cancels a landing seed when send fails.
  void cancelHistorySeedPending({
    required String sessionId,
    required String text,
  }) {
    final store = podRuntime(sessionId)?.history;
    if (store != null) {
      store.cancelSeedPendingUser(sessionId: sessionId, text: text);
      return;
    }
    onCancelSeedHistoryPending?.call(sessionId, text);
  }

  FailedMessageStore get _failedMessageStore => FailedMessageStore(
    fs: _storage.fs,
    rootPath: _storage.appDataRoot,
    locks: _storage.locks.pool('failed-messages'),
  );

  /// Persists the optimistic user bubble for landing create+send (same record
  /// model as History continue) so it survives tab close and app restart.
  Future<FailedMessageRecord?> persistHistoryPending({
    required String workspaceId,
    required String sessionId,
    required String memberId,
    required String text,
    String? deliveryId,
    bool preserveText = false,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty ||
        workspaceId.trim().isEmpty ||
        sessionId.trim().isEmpty) {
      return null;
    }
    final history = ensurePodRuntime(sessionId).history;
    if (history == null) return null;
    final seat = history.memberSeat(sessionId: sessionId, memberId: memberId);
    return seat.persistPendingUser(
      store: _failedMessageStore,
      workspaceId: workspaceId,
      sessionId: sessionId,
      text: preserveText ? text : trimmed,
      deliveryId: deliveryId,
    );
  }

  /// Marks a persisted landing bubble failed instead of rolling it back.
  Future<void> markHistoryPendingFailed({
    required String workspaceId,
    required String sessionId,
    required String memberId,
    required FailedMessageRecord record,
  }) async {
    final history = podRuntime(sessionId)?.history;
    if (history == null) return;
    final seat = history.memberSeat(sessionId: sessionId, memberId: memberId);
    await seat.markPendingFailed(
      store: _failedMessageStore,
      workspaceId: workspaceId,
      sessionId: sessionId,
      record: record,
    );
  }

  /// Clears a delivered pending bubble from memory and disk.
  Future<void> clearHistoryPending({
    required String workspaceId,
    required String sessionId,
    required String memberId,
    required String recordId,
  }) async {
    final trimmed = recordId.trim();
    if (trimmed.isEmpty) return;
    await _failedMessageStore.remove(workspaceId, sessionId, trimmed);
    await podRuntime(sessionId)?.history
        ?.memberSeat(sessionId: sessionId, memberId: memberId)
        .removePendingById(trimmed);
  }

  /// Releases a session's pod: closes its HistoryStore and drops the registry
  /// entry. Called on tab teardown; idempotent.
  Future<void> disposePod(String sessionId) async {
    final pod = _pods.remove(sessionId.trim());
    if (pod == null) return;
    for (final tx in pod.state.sends.transactions) {
      _sendPorts.remove(tx.id);
    }
    _podRegistry.bump();
    await pod.history?.close();
  }

  // ===== SessionLaunchHost =====

  // ===== SessionLaunchHost =====

  void applyState(ChatState next) => emit(next);

  @override
  ChatDataSnapshot stateSnapshot() => ChatDataSnapshot(
    workspaces: state.workspaces,
    sessions: state.sessions,
    visibleWorkspaces: state.visibleWorkspaces,
    visibleSessions: state.visibleSessions,
  );

  @override
  void emitSnapshot(ChatDataSnapshot snapshot) => _emitSnapshot(snapshot);

  @override
  void appendSessionSnapshot(AppSession session) {
    _emitSnapshot(_dataStore.appendSession(stateSnapshot(), session));
  }

  @override
  void replaceSessionSnapshot(AppSession session) {
    final isNew = !state.sessions.any(
      (existing) => existing.sessionId == session.sessionId,
    );
    _emitSnapshot(_dataStore.replaceSession(stateSnapshot(), session));
    if (isNew) onSessionCreated?.call(session);
  }

  @override
  void sessionPersisted(AppSession session) {
    onSessionCreated?.call(session);
  }

  @override
  void removeSessionSnapshot(String sessionId) {
    _emitSnapshot(_dataStore.removeSession(stateSnapshot(), sessionId));
  }

  @override
  void closeSessionTab(String sessionId) {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) return;
    // Domain-driven close: remove from the bar; the port calls teardownSession.
    final port = _workbenchPort;
    if (port != null) {
      port.onSessionTabClosed(tab.workspaceId, sessionId);
    } else {
      unawaited(teardownSession(sessionId));
    }
  }

  @override
  void pushPresenceTarget() => _pushPresenceTarget();

  @override
  ChatTab? get activeTab {
    final wsId = _tabStore.activeWorkspaceId;
    final port = _workbenchPort;
    if (wsId.isNotEmpty && port != null) {
      final scope = port.centerActiveForScope(wsId);
      final sessionId = scope.sessionId;
      if (sessionId != null) {
        final tab = _tabStore.getOpenTabBySessionId(sessionId);
        if (tab != null) return tab;
      }
      // A non-session tab (file/diff) is center-active: no session is active
      // in this workspace — never fall through to another workspace's tabs.
      if (scope.isNonSessionTab) return null;
      // Landing: legacy local-tab runtimes that have not been bar-fed stay
      // reachable within this workspace.
      return _tabStore.tabsForWorkspace(wsId).firstOrNull;
    }
    // Port unwired (tests / legacy): first open tab wins.
    return _tabStore.openTabs.firstOrNull;
  }

  @override
  set activeTeam(TeamProfile? team) => _activeTeam = team;

  @override
  ChatSessionShellFactory get shellFactory => _shellFactory;

  @override
  TabSessionRuntimeCoordinator get sessionRuntime => _sessionRuntime;

  @override
  TabTeamBusCoordinator get teamBus => _teamBus;

  @override
  TabMemberMaterializer get memberMaterializer => _memberMaterializer;

  @override
  TeammateBusMcpGateway get teammateBusMcpGateway => _teammateBusMcpGateway;

  @override
  String? Function(AppSession session)? get teamGenerationTokenIssuer =>
      _teamGenerationTokenIssuer;

  void setTeamGenerationTokenIssuer(
    String? Function(AppSession session)? issuer,
  ) {
    _teamGenerationTokenIssuer = issuer;
  }

  @override
  AgentStatusSeatLookup? get agentStatusSeatLookup => _agentStatusSeatLookup;

  @override
  AgentAttentionCubit? get agentAttentionCubit => _agentAttentionCubit;

  @override
  SeatLeaseCubit? get seatLeaseCubit => _seatLeaseCubit;

  @override
  AskUserAnswerPendingStore? get askUserAnswerPendingStore =>
      _askUserAnswerPendingStore;

  @override
  SessionLifecycleService get lifecycle => _lifecycle;

  @override
  SessionDataStore get dataStore => _dataStore;

  /// True once [ensureSessionsForWorkspace] has loaded this workspace's
  /// sessions from disk. The UI uses this to tell "still loading" apart from
  /// "genuinely empty" so a cold tab switch shows a skeleton, not a flash of
  /// the empty-conversations placeholder.
  bool sessionsLoadedForWorkspace(String workspaceId) =>
      _dataStore.sessionsLoadedForWorkspace(workspaceId);

  /// True once this session's full `session.json` is in memory (not a list row).
  bool sessionHasDocument(String sessionId) =>
      _dataStore.sessionHasDocument(sessionId);

  @override
  SessionRepository? get sessionRepository => _sessionRepository;

  @override
  PostFrameScheduler get postFrameScheduler => _postFrameScheduler;

  @override
  bool Function()? get autoLaunchAllMembersOnConnect =>
      _autoLaunchAllMembersOnConnect;

  @override
  String Function(AgentId tool)? get discoveredAcpAdapterPath =>
      _discoveredAcpAdapterPath;

  @override
  Future<String?> Function(String targetId, String cliValue)?
  get acpAdapterPathOverride => _acpAdapterPathOverride;

  @override
  RemoteMemberBusSetupPort? get remoteBusSetup => _remoteBusSetup;

  @override
  SessionConnectOrchestrator get sessionConnect =>
      _sessionConnect ??
      (_defaultSessionConnect ??= buildDefaultSessionConnectOrchestrator(
        lifecycle: _lifecycle,
        storage: _storage,
        registry: cliRegistry,
        localCliPath: (cli) async => _shellFactory.executableFor(cli),
        sshClientFactory: _shellFactory.sshClientFactory,
        profileById: _shellFactory.profileById,
      ));

  @override
  WorkspaceProvisionCoordinator get workspaceProvision =>
      sessionConnect.workspaceProvision;

  @override
  InstallJobRegistry? get installJobRegistry => _installJobRegistry;

  @override
  AgentCapabilityCatalog get cliRegistry => _lifecycle.cliToolRegistry;

  @override
  AgentExecutionCapabilities get executionCapabilities =>
      _executionCapabilities;

  @override
  Future<TeamProfile?> teamProfileById(String teamId) async {
    final id = teamId.trim();
    if (id.isEmpty) return null;
    if (_activeTeam?.id == id) return _activeTeam;
    return _teamById?.call(id);
  }

  @override
  Future<bool> isWorkspaceRootSandboxEnvOptIn(String workspaceId) async {
    final id = workspaceId.trim();
    if (id.isEmpty) return false;
    for (final w in state.workspaces) {
      if (w.workspaceId == id) return w.rootSandboxEnvOptIn;
    }
    return false;
  }

  @override
  TerminalTheme? resolveTerminalThemeForLaunch() {
    final layout = _layoutCubit;
    if (layout == null) return null;
    return resolveTerminalThemeFromLayout(
      preferences: layout.state.preferences,
      platformBrightness:
          SchedulerBinding.instance.platformDispatcher.platformBrightness,
    );
  }

  /// Localized copy for terminal-less ACP chat sessions. Wired by the app
  /// shell (which owns the locale); null until then — the launch service
  /// falls back to diagnostic strings.
  @override
  AcpChatStrings? Function(AgentId tool)? get acpChatStrings =>
      _acpChatStringsResolver;
  AcpChatStrings? Function(AgentId tool)? _acpChatStringsResolver;
  set acpChatStringsResolver(AcpChatStrings? Function(AgentId tool)? value) =>
      _acpChatStringsResolver = value;

  /// Drops cached Phase A provision for [workspace] (e.g. after folder/target edits).
  void invalidateWorkspaceProvision(Workspace workspace) {
    sessionConnect.invalidateWorkspaceProvision(workspace);
  }

  /// Wired by app_shell after both cubits are constructed.
  void bindPresenceCubit(MemberPresenceCubit cubit) => _presenceCubit = cubit;

  /// Pushed after each idle-watch tick once member presence has been refreshed.
  /// Session spinners follow [SessionActivity.isBusy] on [ChatState.sessionActivities].
  void _updateSessionActivities() {
    if (isClosed) return;
    final reasons = _sessionRuntime.computeReasons();
    final next = <String, SessionActivity>{};
    for (final tab in _tabStore.openTabs) {
      final id = tab.sessionId;
      final prev = state.sessionActivities[id] ?? const SessionActivity();
      final forced = _forcedDisposition.remove(id);
      final activity = reduceSessionActivity(
        previous: prev,
        reasons: reasons[id] ?? const {},
        forced: forced,
      );
      next[id] = activity;
      // Turn-end recency is runtime-agnostic (PTY latch / hook Stop / ACP
      // `_endTurn` all converge here), so the row's "last updated" and the
      // recently-updated order move for every CLI, not just on user input.
      if (sessionTurnJustEnded(previous: prev, next: activity)) {
        _launchService.touchOnTurnEnded(id);
      }
    }
    if (!mapEquals(next, state.sessionActivities)) {
      emit(state.copyWith(sessionActivities: next));
    }
    _syncFollowUpQueuesWithWorking();
  }

  Future<void> _onIdleWatchTick() async {
    await _presenceCubit?.tickFromIdleWatch();
    if (isClosed) return;
    // A reclaimed personal ACP runtime is NOT re-attached here: like a simple
    // PTY session, activation happens on the next send (see the workbench
    // composer's connect-then-send), not by merely viewing the tab — so reading
    // history costs no agent process.
    _updateSessionActivities();
  }

  Future<T> withOperatorDeliveryInFlight<T>(
    String sessionId,
    Future<T> Function() action,
  ) => _operatorDeliveryInFlight.run(sessionId, action);

  /// [withOperatorDeliveryInFlight] plus a `cancelled` check that flips true
  /// when a compose Stop lands while the action is still in flight. Operator
  /// sends (landing first prompt, history continue, follow-up drain) must
  /// observe it before writing to the PTY.
  Future<T> withCancellableOperatorDelivery<T>(
    String sessionId,
    Future<T> Function(bool Function() cancelled) action,
  ) => _operatorDeliveryInFlight.runCancellable(sessionId, action);

  void endOperatorDeliveryInFlight(String sessionId) {
    final id = sessionId.trim();
    if (id.isEmpty) return;
    _forcedDisposition[id] = SessionTurnDisposition.cancelled;
    _operatorDeliveryInFlight.clear(id);
  }

  @visibleForTesting
  bool isOperatorDeliveryInFlight(String sessionId) =>
      _operatorDeliveryInFlight.isInFlight(sessionId);

  void _syncFollowUpQueuesWithWorking() {
    if (isClosed) return;
    final seen = <String>{};
    void notifySeat(String sessionId, String memberId) {
      final seat = followUpSeatKey(sessionId, memberId);
      if (!seen.add(seat)) return;
      final q = _followUpQueue.queueFor(seat);
      if (q.items.isEmpty && q.drain == FollowUpDrainMode.armed) return;
      notifyFollowUpMemberWorking(
        sessionId,
        memberId,
        working: isMemberWorking(sessionId, memberId),
      );
    }

    for (final tab in _tabStore.activeTabs) {
      final mid = tab.selectedMemberId.trim();
      if (mid.isNotEmpty) notifySeat(tab.sessionId, mid);
    }
    for (final seat in _followUpQueue.seats) {
      final parsed = parseFollowUpSeatKey(seat);
      if (parsed == null) continue;
      notifySeat(parsed.$1, parsed.$2);
    }
  }

  void pauseFollowUpQueue(String sessionId, String memberId) {
    _followUpQueue.pause(followUpSeatKey(sessionId, memberId));
  }

  Future<void> resumeFollowUpQueue(String sessionId, String memberId) =>
      _followUpDrainer.resumeAndMaybeDrain(
        followUpSeatKey(sessionId, memberId),
      );

  void notifyFollowUpMemberWorking(
    String sessionId,
    String memberId, {
    required bool working,
  }) {
    unawaited(
      _followUpDrainer.onMemberWorkingChanged(
        followUpSeatKey(sessionId, memberId),
        working: working,
      ),
    );
  }

  /// History continue, follow-up drain, and Terminal deliver share this path.
  Future<HistoryContinueSubmitResult> submitSessionOperatorMessage({
    required String sessionId,
    required String memberId,
    required String message,
    bool preserveWorkbenchView = true,
  }) async {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    final session = tab?.persistedSession;
    if (tab == null || session == null) {
      return const HistoryContinueSubmitResult.failed();
    }

    final isPersonal = session.sessionTeam.trim().isEmpty;
    TeamProfile? team;
    if (!isPersonal) {
      team = await teamProfileById(session.sessionTeam);
    }

    TeamMemberConfig? connectMember;
    if (!isPersonal && team != null) {
      connectMember = resolveSessionChatContinueMember(
        session: session,
        team: team,
        selectedMemberId: memberId,
      );
    }
    final shellMemberId = isPersonal
        ? session.sessionId
        : (connectMember?.id ?? memberId);

    if (message.trim().isEmpty) {
      return const HistoryContinueSubmitResult.failed();
    }

    // The operator is committing to this session. Its tab may have been opened
    // as a replaceable preview (sidebar click), which the next preview open
    // would displace — and a displaced non-running tab is torn down. A send is
    // the commit point, so pin it out of the preview slot first.
    _workbenchPort?.promoteSessionTab(tab.workspaceId, sessionId);

    return withCancellableOperatorDelivery(
      sessionId,
      (cancelled) => submitSessionHistoryReviewMessage(
        sessionId: sessionId,
        memberId: shellMemberId,
        message: message,
        connectRequest: ExistingSessionConnect(
          session: session,
          team: team,
          member: connectMember,
          preserveWorkbenchView: preserveWorkbenchView,
        ),
        resolveChannel: () =>
            resolveOperatorMessageChannel(sessionId, shellMemberId),
        connectWorkspaceSession: connectWorkspaceSession,
        cancelled: cancelled,
        ensureMemberInputReady:
            (sid, mid, {bool directToPty = false, bool Function()? aborted}) =>
                _memberMaterializer.ensureMemberInputReady(
                  sid,
                  mid,
                  directToPty: directToPty,
                  aborted: aborted,
                ),
        deliverUserCommandToMember:
            (sid, mid, text, {bool directToPty = false}) =>
                _sessionRuntime.deliverUserCommandToMember(
                  sid,
                  mid,
                  text,
                  directToPty: directToPty,
                ),
        applyFirstPromptTitle: applyFirstPromptTitle,
        abortMemberInject: _sessionRuntime.abortMemberInject,
      ),
    );
  }

  @protected
  HistoryContinueChannel resolveOperatorMessageChannel(
    String sessionId,
    String shellMemberId,
  ) {
    final bus = _sessionRuntime.busForSession(sessionId);
    return resolveHistoryContinueChannel(
      teamBusInstalled: bus != null,
      memberWaitingForMessage: bus?.isWaitingForMessage(shellMemberId) ?? false,
      memberInTurn: bus?.isMemberInTurn(shellMemberId) ?? false,
    );
  }

  /// Delivers one queued follow-up into a terminal-less ACP seat.
  ///
  /// Returns the operator-shaped result because the drainer only reads `ok`;
  /// the PTY / mailbox side effects must not run for ACP (the cubit owns the
  /// live transcript and the pending-bubble machinery).
  Future<HistoryContinueSubmitResult> _deliverFollowUpToAcpSeat({
    required String workspaceId,
    required String sessionId,
    required String seatMemberId,
    required AcpChatRuntimeCubit acp,
    required String content,
    SendOrigin origin = SendOrigin.history,
    String? replacesMessageId,
  }) async {
    final tx = beginSend(
      SendIntent(
        workspaceId: workspaceId,
        sessionId: sessionId,
        memberId: seatMemberId,
        text: content,
        origin: origin,
        channelHint: SendChannelKind.acp,
        replacesMessageId: replacesMessageId,
      ),
      SendPorts(
        session: const _NoopSendSessionPort(),
        channel: AcpSendChannel(
          (tx) => acp.sendPrompt(tx.intent.text, clientTurnId: tx.id),
        ),
        transcript: SendTranscriptProbe(
          hasLanded: (tx) async => acp.state.messages.any(
            (message) => message.id == tx.id,
          ),
        ),
      ),
    );
    final phase = await awaitSendAccepted(sessionId, tx.id);
    if (phase == SendPhase.accepted) {
      // ACP turns are sequential: latch the drainer so the remaining heads
      // wait for the next idle edge instead of racing the fresh turn.
      notifyFollowUpMemberWorking(sessionId, seatMemberId, working: true);
      return const HistoryContinueSubmitResult(
        ok: true,
        channel: HistoryContinueChannel.pty,
      );
    }
    dismissSend(sessionId, tx.id);
    return const HistoryContinueSubmitResult(
      ok: false,
      channel: HistoryContinueChannel.pty,
    );
  }


  Future<HistoryContinueSubmitResult> _deliverFollowUpAtSeat(
    String seat,
    String content, {
    SendOrigin origin = SendOrigin.history,
    String? replacesMessageId,
  }) async {
    final parsed = parseFollowUpSeatKey(seat);
    if (parsed == null) return const HistoryContinueSubmitResult.failed();

    final sessionId = parsed.$1;
    final memberId = parsed.$2;
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    final session = tab?.persistedSession;
    if (session == null) {
      return const HistoryContinueSubmitResult.failed();
    }

    // Terminal-less ACP seat: deliver into that seat's cubit. The operator
    // PTY / mailbox path below never reaches an ACP runtime. The seat key's
    // member id is the runtime map key for both personal aliases (session id)
    // and mixed seats (member id).
    final acp = tab?.acpRuntimes[memberId];
    if (acp != null) {
      return _deliverFollowUpToAcpSeat(
        workspaceId: session.workspaceId,
        sessionId: sessionId,
        seatMemberId: memberId,
        acp: acp,
        content: content,
        origin: origin,
        replacesMessageId: replacesMessageId,
      );
    }

    final isPersonal = session.sessionTeam.trim().isEmpty;
    TeamProfile? team;
    if (!isPersonal) {
      team = await teamProfileById(session.sessionTeam);
    }
    final connectMember = !isPersonal && team != null
        ? resolveSessionChatContinueMember(
            session: session,
            team: team,
            selectedMemberId: memberId,
          )
        : null;
    final shellMemberId = isPersonal
        ? session.sessionId
        : (connectMember?.id ?? memberId);
    // Mixed seat queued without an explicit selection: the resolved lead may
    // itself be the terminal-less ACP seat.
    final resolvedAcp = shellMemberId == memberId
        ? null
        : tab?.acpRuntimes[shellMemberId];
    if (resolvedAcp != null) {
      return _deliverFollowUpToAcpSeat(
        workspaceId: session.workspaceId,
        sessionId: sessionId,
        seatMemberId: memberId,
        acp: resolvedAcp,
        content: content,
        origin: origin,
        replacesMessageId: replacesMessageId,
      );
    }
    final workspaceId = session.workspaceId;

    final peek = await resolveOperatorMessageChannel(
      sessionId,
      shellMemberId,
    );
    final tx = beginSend(
      SendIntent(
        workspaceId: workspaceId,
        sessionId: sessionId,
        memberId: shellMemberId,
        text: content,
        origin: origin,
        channelHint: peek == HistoryContinueChannel.mailbox
            ? SendChannelKind.mailbox
            : SendChannelKind.pty,
        replacesMessageId: replacesMessageId,
      ),
      SendPorts(
        session: const _NoopSendSessionPort(),
        channel: _OperatorResultChannel(
          (tx) => submitSessionOperatorMessage(
            sessionId: sessionId,
            memberId: shellMemberId,
            message: tx.intent.text,
          ),
        ),
        transcript: SendTranscriptProbe(hasLanded: (_) async => false),
      ),
    );
    final phase = await awaitSendAccepted(sessionId, tx.id);
    if (phase == SendPhase.failed || phase == SendPhase.cancelled) {
      dismissSend(sessionId, tx.id);
      return const HistoryContinueSubmitResult.failed();
    }
    final mailId = podRuntime(sessionId)
        ?.sendStore
        ?.state
        .byId(tx.id)
        ?.mailId;
    if (mailId != null) {
      await podRuntime(sessionId)
          ?.history
          ?.seatOf(sessionId: sessionId, memberId: shellMemberId)
          ?.refreshMailboxTimeline();
      return HistoryContinueSubmitResult(
        ok: true,
        channel: HistoryContinueChannel.mailbox,
        mailId: mailId,
      );
    }
    onSessionHistoryStale?.call(sessionId);
    softReloadPodHistorySeat(sessionId, shellMemberId);
    return const HistoryContinueSubmitResult(
      ok: true,
      channel: HistoryContinueChannel.pty,
    );
  }

  @protected
  void softReloadPodHistorySeat(String sessionId, String memberId) {
    unawaited(
      podRuntime(sessionId)?.history
              ?.memberSeat(sessionId: sessionId, memberId: memberId)
              .softReload(force: true) ??
          Future<void>.value(),
    );
  }

  /// History / Terminal operator submit latched a seat turn — refresh session
  /// working and clear sticky permission waiting so the sidebar spinner can show.
  void _onOperatorTurnLatched(String sessionId, String memberId) {
    final attention = _agentAttentionCubit;
    if (attention != null && memberId.trim().isNotEmpty) {
      // Why: [userTurnActive] already lights the spinner. Stamping
      // attention.working here pins [sessionIsAgentActive] for CLIs without
      // Stop/done (Cursor simple), so the sidebar stays busy after PTY quiet.
      // Clear any prior waiting/working seat so a fresh submit is not locked.
      attention.clearSeat(sessionId: sessionId, memberId: memberId);
    }
    _updateSessionActivities();
  }

  /// PTY-quiet turn end — clears the attention working seat for CLIs whose
  /// done event may be unreliable (`requiresPtyFallback`). The checkpoint ran
  /// before the seat was published idle (see [TabSessionIdleWatch]). Only
  /// fires after the shell turn latch ends (PTY quiet after turn activity), so
  /// it never mis-clears a `waiting` permission seat (clearWorkingIfWorking is
  /// waiting-safe) and defers while a doorbell is still pending.
  void _onTurnEnded(String sessionId, String memberId) {
    if (memberId.trim().isEmpty) return;
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    final session = tab?.persistedSession;
    if (tab == null || session == null) return;
    final attention = _agentAttentionCubit;
    if (attention == null) return;
    final cli = _cliForPtySeat(session, memberId);
    final cap = _executionCapabilities.capability<TeamBehaviorCapability>(cli);
    if (cap == null || !cap.requiresPtyFallback) return;
    final bus = tab.teamBus;
    if (bus != null && bus.hasPendingDoorbell(memberId)) return;
    attention.clearWorkingIfWorking(sessionId: sessionId, memberId: memberId);
  }

  AgentId _cliForPtySeat(AppSession session, String memberId) {
    return SessionMemberCliResolver.resolve(
      persistedSession: session,
      team: _activeTeam,
      memberId: memberId,
      cliForMember: (team, id, {globalPresets = const []}) => memberLaunchCli(
        team: team,
        member:
            _rosterMemberFor(team, id) ?? TeamMemberConfig(id: id, name: id),
        globalPresets: globalPresets,
      ),
      globalPresets: _lifecycle.globalPresets,
    );
  }

  /// Snapshot this seat for the turn that just finished.
  ///
  /// Runs before the seat is published idle: a follow-up drain or a queued
  /// doorbell reads that idle edge, and it must not start a new turn while
  /// [SeatRewindStore.commitTurn] is still walking the work tree.
  Future<void> _checkpointPtyTurn(String sessionId, String memberId) =>
      _ptyCheckpoints.checkpointTurn(sessionId, memberId);

  /// Shell turn latch rose (`inTurn` false → true). That is the start of a
  /// quiet-end turn, including Cursor where attention may never enter working.
  void _onShellTurnStarted(String sessionId, String memberId) =>
      _ptyCheckpoints.onShellTurnStarted(sessionId, memberId);

  void _capturePtyTurnBaselines(
    AgentAttentionState previous,
    AgentAttentionState next,
  ) {
    for (final entry in next.seats.entries) {
      if (entry.value.attention != AgentSeatAttention.working) continue;
      if (previous.seats[entry.key]?.attention == AgentSeatAttention.working) {
        continue;
      }
      final sep = entry.key.indexOf('\u0000');
      if (sep <= 0) continue;
      final sessionId = entry.key.substring(0, sep);
      final memberId = entry.key.substring(sep + 1);
      if (memberId.isEmpty) continue;
      _ptyCheckpoints.rememberBaseline(sessionId, memberId);
    }
  }

  /// Records the latest visible id at turn start. The first signal wins.
  void _rememberPtyTurnBaseline(String sessionId, String memberId) =>
      _ptyCheckpoints.rememberBaseline(sessionId, memberId);

  // ----- PtyCheckpointHost -----

  @override
  AppSession? ptySessionFor(String sessionId) =>
      _tabStore.getOpenTabBySessionId(sessionId)?.persistedSession;

  @override
  bool ptyIsAcp(AppSession session, String memberId) =>
      isAcpChatSession(session) || isAcpChatSeat(session, memberId);

  @override
  AgentId ptyCliFor(AppSession session, String memberId) =>
      _cliForPtySeat(session, memberId);

  @override
  String? ptyNativeSessionId(AppSession session, String memberId, AgentId cli) {
    return session.isSimple
        ? session.nativeSessionIds[cli.value]
        : session.bindingFor(memberId)?.nativeSessionIds[cli.value];
  }

  @override
  List<AiMessage>? ptySeatMessages(String sessionId, String historyMemberId) {
    return podRuntime(sessionId)?.history
        ?.seatOf(sessionId: sessionId, memberId: historyMemberId)
        ?.loadedMessages;
  }

  @override
  List<AiMessage>? ptyLoaderMessages(
    String sessionId,
    String historyMemberId,
  ) => _loaderVisible(sessionId, historyMemberId);

  @override
  Future<void> ptyReloadSeat(String sessionId, String historyMemberId) async {
    final seat = podRuntime(
      sessionId,
    )?.history?.seatOf(sessionId: sessionId, memberId: historyMemberId);
    if (seat != null) await seat.softReload(force: true);
  }

  @override
  Future<void> ptyWaitForHistory(
    String sessionId,
    String historyMemberId,
  ) async {
    await historyLoader?.waitForVisibleMessages(
      sessionId: sessionId,
      memberId: historyMemberId,
    );
  }

  @override
  Future<void> ptyCommitCheckpoint({
    required SeatRewindStore store,
    required String messageId,
    required String userMessageId,
    required String? nativeSessionId,
  }) async {
    final hook = debugCommitPtyTurn;
    if (hook != null) {
      await hook(
        gitDir: store.gitDir,
        workTree: store.workTree,
        target: store.target,
        messageId: messageId,
        userMessageId: userMessageId,
        nativeSessionId: nativeSessionId,
      );
      return;
    }
    await store.commitTurn(
      messageId: messageId,
      userMessageId: userMessageId,
      nativeSessionId: nativeSessionId,
      gate: _rewindGate,
    );
  }

  @override
  void ptyHistoryChanged(String sessionId) =>
      _rewindGate.noteHistoryChanged(sessionId);

  List<AiMessage>? _loaderVisible(String sessionId, String historyMemberId) {
    final loader = historyLoader;
    if (loader == null) return null;
    final token = loader.cacheToken(
      sessionId: sessionId,
      memberId: historyMemberId,
    );
    if (token == null) return null;
    return loader.visibleMessages(
      sessionId: sessionId,
      memberId: historyMemberId,
      token: token,
    );
  }

  /// Roster member by id from the active team, or null when the member is not
  /// in the team (personal sessions resolve their CLI via [AppSession.cli]).
  TeamMemberConfig? _rosterMemberFor(TeamProfile team, String memberId) {
    final session = _activeTab?.persistedSession;
    final members = session == null
        ? runtimeRosterMembers(team)
        : sessionRosterMembers(session, team);
    for (final member in members) {
      if (member.id == memberId) return member;
    }
    return null;
  }

  /// Mixed `wait_for_message` park — drop PreToolUse working so the sidebar
  /// spinner matches member presence (bus idle while the MCP tool blocks).
  void _onMemberWaitEntered(String sessionId, String memberId) {
    final attention = _agentAttentionCubit;
    if (attention == null || memberId.trim().isEmpty) return;
    attention.clearSeat(sessionId: sessionId, memberId: memberId);
    attention.applyEvent(
      sessionId: sessionId,
      memberId: memberId,
      event: const AgentStatusEvent(state: AgentSeatAttention.done),
      skipPermissions: false,
    );
  }

  /// Seat attention just became [AgentSeatAttention.done] — end that member's
  /// turn latch. PTY quiet no longer ends Claude/Codex/OpenCode/flashskyai;
  /// Cursor still ends on quiet, and this path is idempotent if quiet won.
  Future<void> _endMemberTurnsForNewlyDoneSeats(
    AgentAttentionState previous,
    AgentAttentionState next,
  ) async {
    final pending = <Future<void>>[];
    for (final entry in next.seats.entries) {
      if (entry.value.attention != AgentSeatAttention.done) continue;
      if (previous.seats[entry.key]?.attention == AgentSeatAttention.done) {
        continue;
      }
      final sep = entry.key.indexOf('\u0000');
      if (sep <= 0) continue;
      final sessionId = entry.key.substring(0, sep);
      final memberId = entry.key.substring(sep + 1);
      if (memberId.isEmpty) continue;
      pending.add(
        _checkpointPtyTurn(sessionId, memberId).whenComplete(
          () => _sessionRuntime.endMemberTurn(sessionId, memberId),
        ),
      );
    }
    if (pending.isEmpty) return;
    await Future.wait(pending);
  }

  @visibleForTesting
  void updateWorkingSessionsForTest(Set<String> ids) {
    if (isClosed) return;
    emit(
      state.copyWith(
        sessionActivities: {
          for (final id in ids)
            id: const SessionActivity(
              reasons: {SessionBusyReason.inTurn},
              hadTurn: true,
            ),
        },
      ),
    );
  }

  @visibleForTesting
  void debugOnTurnEnded(String sessionId, String memberId) =>
      _onTurnEnded(sessionId, memberId);

  @visibleForTesting
  Future<void> debugCheckpointPtyTurn(String sessionId, String memberId) =>
      _checkpointPtyTurn(sessionId, memberId);

  @visibleForTesting
  void debugNotePtyTurnStarted(String sessionId, String memberId) =>
      _rememberPtyTurnBaseline(sessionId, memberId);

  @visibleForTesting
  void debugPublishRewindHistory(String sessionId) =>
      _publishRewindHistory(sessionId);

  @visibleForTesting
  void debugTickIdleWatch() => _sessionRuntime.debugTickIdleWatch();

  @visibleForTesting
  void debugTickReclaimWatch() => _sessionRuntime.debugTickReclaimWatch();

  @visibleForTesting
  void debugRecomputeWorkingSessions() => _updateSessionActivities();

  /// Seat-level working for compose stop button (mirrors members panel rules).
  bool isMemberWorking(String sessionId, String memberId) {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) return false;

    // Terminal-less ACP seats have no PTY shell, so the shell/presence path
    // below can never report them busy. The cubit's inTurn is the same truth
    // the members panel publishes via `acpCubitMemberPresence`; the compose
    // submit gate reads this to queue follow-ups instead of dropping them.
    final acp = tab.acpRuntimes[memberId];
    if (acp != null) return !acp.isClosed && acp.state.inTurn;

    final presence = _presenceCubit?.state.presence ?? const {};
    final sessionWorking = _sessionRuntime.sessionWorking;
    final usesPresenceSnapshot = sessionWorking.usesPresenceSnapshotForTab(
      tab: tab,
      activeSessionId: activeTab?.sessionId,
      presenceNonEmpty: presence.isNotEmpty,
    );

    return sessionWorking.isMemberWorking(
      tab: tab,
      memberId: memberId,
      team: _teamForSessionTab(tab),
      globalPresets: _lifecycle.globalPresets,
      presence: presence,
      usePresenceSnapshot: usesPresenceSnapshot,
    );
  }

  /// Cancels in-flight PTY inject and sends CLI turn-interrupt bytes to the seat.
  Future<void> interruptSelectedMemberTurn({
    String? sessionId,
    String? memberId,
  }) async {
    final sid = sessionId ?? activeTab?.sessionId;
    if (sid == null) return;
    final tab = _tabStore.getOpenTabBySessionId(sid);
    if (tab == null) return;
    final mid = (memberId ?? tab.selectedMemberId).trim();
    if (mid.isEmpty) return;

    final cli = SessionMemberCliResolver.resolve(
      persistedSession: tab.persistedSession,
      team: _teamForSessionTab(tab),
      memberId: mid,
      cliForMember: _shellFactory.cliForMember,
      globalPresets: _lifecycle.globalPresets,
    );

    // Clear the seat before PTY writes so sidebar / compose Stop drop immediately
    // instead of waiting for interrupt-plan gaps. An interrupted turn never
    // reaches a CLI `Stop`/done hook (the PTY may die non-zero, or the CLI parks
    // at a prompt), so without this the attention busy arm stays lit until TTL.
    clearAgentStatusSeat(sessionId: sid, memberId: mid);
    _sessionRuntime.endMemberTurn(sid, mid);
    _forcedDisposition[sid] = SessionTurnDisposition.cancelled;
    endOperatorDeliveryInFlight(sid);
    _updateSessionActivities();
    await _turnInterrupt.interrupt(
      sessionId: sid,
      memberId: mid,
      shell: tab.shells[mid],
      cli: cli,
    );
  }

  /// Answers AskUserQuestion via the CLI capability facade (PTY digit inject
  /// or pending store). [memberId] is the shell key (`sessionId` for simple,
  /// member id for team) — same as seat attention.
  ///
  /// On [AskUserAnswerOk], optimistically dismisses the waiting card via
  /// [AgentAttentionCubit.markAskAnswered]. Failures leave attention unchanged.
  Future<AskUserAnswerResult> answerAskUserQuestion({
    required String sessionId,
    required String memberId,
    required int optionIndex,
    List<int>? optionIndices,
    String? askRequestId,
    List<List<String>>? answers,
    String? freeText,
    List<String?>? freeTexts,
  }) async {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) {
      return const AskUserAnswerFailed('session_not_found');
    }
    final mid = memberId.trim();
    if (mid.isEmpty) {
      return const AskUserAnswerFailed('member_not_found');
    }
    final cli = SessionMemberCliResolver.resolve(
      persistedSession: tab.persistedSession,
      team: _teamForSessionTab(tab),
      memberId: mid,
      cliForMember: _shellFactory.cliForMember,
      globalPresets: _lifecycle.globalPresets,
    );
    final resolvedAskRequestId = _resolveAskRequestId(
      sessionId: sessionId,
      memberId: mid,
      askRequestId: askRequestId,
    );
    final result = await _askUserAnswer.answer(
      cli: cli,
      sessionId: sessionId,
      memberId: mid,
      shell: tab.shells[mid],
      askRequestId: resolvedAskRequestId,
      optionIndex: optionIndex,
      optionIndices: optionIndices,
      answers: answers,
      freeText: freeText,
      freeTexts: freeTexts,
      questions: _agentAttentionCubit?.state
          .entryFor(sessionId: sessionId, memberId: mid)
          ?.lastEvent
          ?.askUserQuestions,
    );
    if (result is AskUserAnswerOk) {
      _agentAttentionCubit?.markAskAnswered(
        sessionId: sessionId,
        memberId: mid,
      );
    }
    return result;
  }

  /// Cancels a pending AskUserQuestion (PTY Esc or pending reject).
  ///
  /// Successful cancel also optimistically dismisses waiting attention.
  Future<AskUserAnswerResult> cancelAskUserQuestion({
    required String sessionId,
    required String memberId,
    String? askRequestId,
  }) async {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) {
      return const AskUserAnswerFailed('session_not_found');
    }
    final mid = memberId.trim();
    if (mid.isEmpty) {
      return const AskUserAnswerFailed('member_not_found');
    }
    final cli = SessionMemberCliResolver.resolve(
      persistedSession: tab.persistedSession,
      team: _teamForSessionTab(tab),
      memberId: mid,
      cliForMember: _shellFactory.cliForMember,
      globalPresets: _lifecycle.globalPresets,
    );
    final resolvedAskRequestId = _resolveAskRequestId(
      sessionId: sessionId,
      memberId: mid,
      askRequestId: askRequestId,
    );
    final result = await _askUserAnswer.cancel(
      cli: cli,
      sessionId: sessionId,
      memberId: mid,
      shell: tab.shells[mid],
      askRequestId: resolvedAskRequestId,
    );
    if (result is AskUserAnswerOk) {
      _agentAttentionCubit?.markAskAnswered(
        sessionId: sessionId,
        memberId: mid,
      );
    }
    return result;
  }

  /// Answers a permission request from the chat card. OpenCode (plugin SDK
  /// channel) maps [AgentPermissionReplyKind] to its `once` / `always` /
  /// `reject` string via the pending store; the Claude family (hook-hold
  /// channel) completes the held `PermissionRequest` hook — `alwaysPayload`
  /// echoes the selected suggestion's `permission_suggestions` entry.
  ///
  /// On [AskUserAnswerOk], optimistically dismisses the waiting card via
  /// [AgentAttentionCubit.markAskAnswered]. Failures leave attention unchanged.
  Future<AskUserAnswerResult> answerPermissionRequest({
    required String sessionId,
    required String memberId,
    String? permissionRequestId,
    required AgentPermissionReplyKind kind,
    Object? alwaysPayload,
  }) async {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) {
      return const AskUserAnswerFailed('session_not_found');
    }
    final mid = memberId.trim();
    if (mid.isEmpty) {
      return const AskUserAnswerFailed('member_not_found');
    }
    final cli = SessionMemberCliResolver.resolve(
      persistedSession: tab.persistedSession,
      team: _teamForSessionTab(tab),
      memberId: mid,
      cliForMember: _shellFactory.cliForMember,
      globalPresets: _lifecycle.globalPresets,
    );
    final resolvedRequestId = _resolveAskRequestId(
      sessionId: sessionId,
      memberId: mid,
      askRequestId: permissionRequestId,
    );
    final result = await _askUserAnswer.answerPermission(
      cli: cli,
      sessionId: sessionId,
      memberId: mid,
      requestId: resolvedRequestId,
      kind: kind,
      alwaysPayload: alwaysPayload,
    );
    if (result is AskUserAnswerOk) {
      _agentAttentionCubit?.markAskAnswered(
        sessionId: sessionId,
        memberId: mid,
      );
    }
    return result;
  }

  /// Releases the seat's held Claude-family permission hook (card "answer in
  /// terminal"): the gateway answers `{}` and the native TUI prompt appears.
  Future<AskUserAnswerResult> releasePermissionToTerminal({
    required String sessionId,
    required String memberId,
  }) async {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) {
      return const AskUserAnswerFailed('session_not_found');
    }
    final mid = memberId.trim();
    if (mid.isEmpty) {
      return const AskUserAnswerFailed('member_not_found');
    }
    final cli = SessionMemberCliResolver.resolve(
      persistedSession: tab.persistedSession,
      team: _teamForSessionTab(tab),
      memberId: mid,
      cliForMember: _shellFactory.cliForMember,
      globalPresets: _lifecycle.globalPresets,
    );
    return _askUserAnswer.releasePermission(
      cli: cli,
      sessionId: sessionId,
      memberId: mid,
    );
  }

  /// Approves the pending Claude `ExitPlanMode` plan from the chat card
  /// (completes the held PreToolUse hook, and the follow-up PermissionRequest
  /// hook when present). On success, optimistically dismisses the waiting
  /// attention.
  Future<ExitPlanApprovalResult> approveExitPlanMode({
    required String sessionId,
    required String memberId,
    required String toolUseId,
    String? planText,
    String? planFilePath,
  }) async {
    final result = await _exitPlanApproval.approve(
      sessionId: sessionId,
      memberId: memberId,
      toolUseId: toolUseId,
      planText: planText,
      planFilePath: planFilePath,
    );
    if (result is ExitPlanApprovalOk) {
      _agentAttentionCubit?.dismissWaitingPlanApproval(
        sessionId: sessionId,
        memberId: memberId,
      );
    }
    return result;
  }

  /// Rejects the pending Claude `ExitPlanMode` plan (keeps the agent in plan
  /// mode). On success, optimistically dismisses the waiting attention.
  Future<ExitPlanApprovalResult> rejectExitPlanMode({
    required String sessionId,
    required String memberId,
    required String toolUseId,
    String? planText,
    String? planFilePath,
  }) async {
    final result = await _exitPlanApproval.reject(
      sessionId: sessionId,
      memberId: memberId,
      toolUseId: toolUseId,
      planText: planText,
      planFilePath: planFilePath,
    );
    if (result is ExitPlanApprovalOk) {
      _agentAttentionCubit?.dismissWaitingPlanApproval(
        sessionId: sessionId,
        memberId: memberId,
      );
    }
    return result;
  }

  /// Prefer an explicit id; otherwise read OpenCode/Claude ask id from the
  /// seat's last attention event when available.
  String? _resolveAskRequestId({
    required String sessionId,
    required String memberId,
    required String? askRequestId,
  }) {
    final explicit = askRequestId?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final fromAttention = _agentAttentionCubit?.state
        .entryFor(sessionId: sessionId, memberId: memberId)
        ?.lastEvent
        ?.askRequestId
        ?.trim();
    if (fromAttention != null && fromAttention.isNotEmpty) {
      return fromAttention;
    }
    return askRequestId;
  }

  TeamProfile? _teamForSessionTab(ChatTab tab) {
    final session = tab.persistedSession;
    if (session == null || session.sessionTeam.trim().isEmpty) return null;
    final teamId = session.sessionTeam.trim();
    if (_activeTeam?.id == teamId) return _activeTeam;
    return null;
  }

  /// Exercises History/Terminal submit → [onAfterTurnLatched] without PTY I/O.
  @visibleForTesting
  void debugNotifyOperatorTurnLatched(String sessionId, String memberId) =>
      _onOperatorTurnLatched(sessionId, memberId);

  void _pushPresenceTarget() {
    final cubit = _presenceCubit;
    if (cubit == null) return;
    final tab = _activeTab;
    if (tab == null || _isPersonalSessionTab(tab)) {
      // Simple / unteamed shells are keyed by session id, not roster member
      // ids. Polling the team roster against them marks every member offline.
      // Null target keeps last-known presence (hysteresis) until a team tab
      // is active again.
      cubit.updateTarget(null);
      return;
    }
    cubit.updateTarget(
      PresenceTarget(
        cliTeamName: tab.effectiveCliTeamName,
        memberToolConfigDir: tab.memberToolConfigDir,
        shells: tab.shells,
        session: _presenceSessionContext(tab),
      ),
    );
  }

  /// Persisted simple sessions only. Local/test tabs without a session keep
  /// the previous push behavior (workspace-switch tests have no AppSession).
  bool _isPersonalSessionTab(ChatTab tab) {
    final session = tab.persistedSession;
    if (session == null) return false;
    return session.sessionTeam.trim().isEmpty;
  }

  PresenceSessionContext? _presenceSessionContext(ChatTab tab) {
    final team = _teamForSessionTab(tab);
    if (team == null) return null;
    return PresenceSessionContext(
      team: team,
      appSession: tab.persistedSession,
      teamBus: tab.teamBus,
      globalPresets: _lifecycle.globalPresets,
      acpSeatPresence: (memberId) {
        final cubit = tab.acpRuntimes[memberId];
        if (cubit == null) return null;
        final state = cubit.state;
        return acpCubitMemberPresence(
          launching: state.phase == AcpChatPhase.launching,
          ended: state.phase == AcpChatPhase.ended,
          inTurn: state.inTurn,
        );
      },
    );
  }

  /// Switches the foreground workspace in the session runtime registry. Called
  /// by the workspace page whenever the active workspace changes. Bar presence
  /// / order / active are owned by the workbench bar.
  void setActiveWorkspace(String workspaceId) {
    _tabStore.setActiveWorkspaceId(workspaceId);
    // Re-push the presence target: the previous workspace's session may still
    // be the target (connect events are workspace-agnostic), which would leave
    // the members panel computing against the wrong shells after a switch.
    _pushPresenceTarget();
  }

  /// Switches the foreground workspace and session visibility scope in one
  /// [emit]. Use on workspace tab activation so [setTeamSessionScope] does not
  /// fire a second rebuild on the next frame.
  void activateWorkspaceTab({
    required String workspaceTabKey,
    required bool scopeSessionsToSelectedTeam,
    String? selectedTeamId,
  }) {
    _tabStore.setActiveWorkspaceId(workspaceTabKey);
    // Re-push the presence target for the now-active workspace's session.
    // Without this the target stays pinned to a session that connected while
    // another workspace was foreground, leaving that workspace's members panel
    // permanently offline after switching back.
    _pushPresenceTarget();
    if (_dataStore.setScope(
      scopeSessionsToSelectedTeam: scopeSessionsToSelectedTeam,
      selectedTeamId: selectedTeamId,
    )) {
      _emitSnapshot(
        _dataStore.deriveSnapshot(
          workspaces: state.workspaces,
          sessions: state.sessions,
        ),
      );
    }
  }

  /// SessionLaunchHost port: bar presence/order is the strip's job — there is
  /// nothing left to republish. Kept so launch-pipeline callers compile.
  @override
  void refreshActiveWorkspaceTabs() {}

  static void _defaultPostFrameScheduler(VoidCallback callback) {
    WidgetsBinding.instance.addPostFrameCallback((_) => callback());
  }

  void setTeamSessionScope({
    required bool scopeSessionsToSelectedTeam,
    String? selectedTeamId,
  }) {
    if (!_dataStore.setScope(
      scopeSessionsToSelectedTeam: scopeSessionsToSelectedTeam,
      selectedTeamId: selectedTeamId,
    )) {
      return;
    }
    _emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: state.sessions,
      ),
    );
  }

  void _emitSnapshot(ChatDataSnapshot snap, {ChatState? base}) {
    final s = base ?? state;
    emit(
      s.copyWith(
        workspaces: snap.workspaces,
        sessions: snap.sessions,
        visibleWorkspaces: snap.visibleWorkspaces,
        visibleSessions: snap.visibleSessions,
      ),
    );
  }

  ChatTab? get _activeTab => activeTab;

  TerminalSession? get currentSession {
    final tab = _activeTab;
    if (tab == null) return null;
    final memberShell = tab.shells[tab.selectedMemberId];
    return memberShell ?? tab.resumeSession;
  }

  /// Session workspace path for the active tab (used to resolve relative file links).
  String get activeTabWorkingDirectory {
    final tab = _activeTab;
    if (tab == null) return _storage.cwd;
    return _tabStore
        .workingDirectoryAndAddDirsForTab(
          tab,
          state.sessions,
          workspaces: state.workspaces,
        )
        .$1;
  }

  /// Last launch failure for the active tab, or [ChatState.sessionLaunchError].
  String? get activeLaunchError {
    final error = _activeTab?.info.launchError;
    if (error != null && error.isNotEmpty) return error;
    final pending = state.sessionLaunchError;
    if (pending != null && pending.isNotEmpty) return pending;
    return null;
  }

  @override
  Future<void> loadWorkspaceData(SessionRepository repo) async {
    _emitSnapshot(await _dataStore.loadWorkspaceData(repo));
  }

  /// Home index: workspace manifests only; sessions hydrate separately.
  Future<void> loadWorkspaceIndex(SessionRepository repo) async {
    _emitSnapshot(await _dataStore.loadWorkspaceIndex(repo));
  }

  Future<void> hydrateAllSessions(SessionRepository repo) async {
    final sessions = await _dataStore.loadSessions(repo);
    _dataStore.markWorkspacesSessionsHydrated(
      state.workspaces.map((workspace) => workspace.workspaceId),
    );
    for (final session in sessions) {
      _dataStore.markSessionDocument(session.sessionId);
    }
    _emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
    );
  }

  /// Loads [workspaceId] sessions from disk when the UI needs them.
  Future<void> ensureSessionsForWorkspace(String workspaceId) async {
    final repo = _sessionRepository;
    final id = workspaceId.trim();
    if (repo == null || id.isEmpty) return;
    if (_dataStore.sessionsLoadedForWorkspace(id)) return;

    final inflight = _sessionHydrationByWorkspace[id];
    if (inflight != null) {
      await inflight;
      return;
    }

    final load = _hydrateWorkspaceSessions(repo, id);
    _sessionHydrationByWorkspace[id] = load;
    try {
      await load;
    } finally {
      _sessionHydrationByWorkspace.remove(id);
    }
  }

  /// Re-reads one workspace's session list even when it was already hydrated.
  ///
  /// Used by the mobile session-plane client when the desktop creates or
  /// removes a session: the home-plane files changed but SFTP has no watcher.
  Future<void> refreshSessionsForWorkspace(String workspaceId) async {
    final repo = _sessionRepository;
    final id = workspaceId.trim();
    if (repo == null || id.isEmpty) return;
    final inflight = _sessionHydrationByWorkspace[id];
    if (inflight != null) {
      await inflight;
      return;
    }
    final load = _hydrateWorkspaceSessions(repo, id).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      appLogger.e(
        '[chat] session refresh failed workspace=$id: $error',
        error: error,
        stackTrace: stackTrace,
      );
    });
    _sessionHydrationByWorkspace[id] = load;
    try {
      await load;
    } finally {
      _sessionHydrationByWorkspace.remove(id);
    }
  }

  /// Refreshes a workspace's sessions from the shared home.
  ///
  /// If the workspace itself was created on another device, reload the home
  /// workspace index first; otherwise this is the same cheap session-list read
  /// as [refreshSessionsForWorkspace].
  Future<void> refreshWorkspaceFromHome(String workspaceId) async {
    final repo = _sessionRepository;
    final id = workspaceId.trim();
    if (repo == null || id.isEmpty) return;
    appLogger.i('[chat] refresh from home workspace=$id');
    if (!state.workspaces.any((workspace) => workspace.workspaceId == id)) {
      try {
        final workspaces = await repo.loadWorkspacesIndex();
        if (isClosed) return;
        // Merge the new workspace into state without resetting the resident
        // session lists; `loadWorkspaceIndex` clears them and would blank
        // every other workspace until it is rehydrated.
        _emitSnapshot(
          _dataStore.deriveSnapshot(
            workspaces: workspaces,
            sessions: state.sessions,
          ),
        );
      } on Object catch (error, stackTrace) {
        appLogger.e(
          '[chat] workspace index refresh failed workspace=$id: $error',
          error: error,
          stackTrace: stackTrace,
        );
        return;
      }
    }
    await refreshSessionsForWorkspace(id);
    if (isClosed) return;
    final count = state.sessions
        .where((session) => session.workspaceId == id)
        .length;
    appLogger.i('[chat] refresh from home done workspace=$id sessions=$count');
  }

  /// Adds a lightweight placeholder for a remote session before its
  /// `session.json` is hydrated over SFTP.
  ///
  /// The session plane can report a session the mobile home has never listed.
  /// Without a local row the sidebar filters it out (it only renders known
  /// `AppSession`s) and the user cannot open it until a manual refresh lands.
  void upsertRemoteSessionHint({
    required String sessionId,
    required String workspaceId,
  }) {
    if (isClosed) return;
    final sid = sessionId.trim();
    final wid = workspaceId.trim();
    if (sid.isEmpty || wid.isEmpty) return;
    if (state.sessions.any((session) => session.sessionId == sid)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final hint = AppSession(
      sessionId: sid,
      workspaceId: wid,
      display: sid,
      createdAt: now,
      updatedAt: now,
    );
    emit(state.copyWith(sessions: [...state.sessions, hint]));
  }

  /// Inserts a session row adopted from a `session.create` intent.
  ///
  /// Does not fire [onSessionCreated]: the authority already broadcast the row
  /// and must not echo another create back to the client.
  void adoptRemoteSession(AppSession session) {
    if (isClosed) return;
    final id = session.sessionId.trim();
    if (id.isEmpty) return;
    final sessions = [...state.sessions];
    final index = sessions.indexWhere((item) => item.sessionId == id);
    if (index < 0) {
      sessions.add(session);
    } else {
      sessions[index] = _mergeSessionListRow(sessions[index], session);
    }
    _emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
    );
  }

  /// Applies a `session.list` delta from the authority.
  ///
  /// Existing full rows are kept; only missing placeholders are replaced by
  /// the lighter list entry. This keeps a mobile-created full session intact
  /// when its own row echoes back.
  void applyRemoteSessionList({
    required String workspaceId,
    List<Map<String, Object?>> upserted = const [],
    List<String> removed = const [],
  }) {
    if (isClosed) return;
    final wid = workspaceId.trim();
    if (wid.isEmpty) return;
    final sessions = [...state.sessions];
    final removedIds = removed.toSet();
    if (removedIds.isNotEmpty) {
      sessions.removeWhere(
        (session) =>
            session.workspaceId == wid &&
            removedIds.contains(session.sessionId),
      );
    }
    for (final raw in upserted) {
      final entry = SessionListEntry.fromJson(raw);
      final id = entry.sessionId.trim();
      if (id.isEmpty) continue;
      final candidate = entry.toListSession(wid);
      final index = sessions.indexWhere((item) => item.sessionId == id);
      if (index < 0) {
        sessions.add(candidate);
      } else {
        sessions[index] = _mergeSessionListRow(sessions[index], candidate);
      }
    }
    _emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
    );
  }

  static AppSession _mergeSessionListRow(AppSession current, AppSession row) {
    return current.copyWith(
      display: row.display.trim().isEmpty ? current.display : row.display,
      folders: row.folders.isEmpty ? current.folders : row.folders,
      sessionTeam: row.sessionTeam.isEmpty
          ? current.sessionTeam
          : row.sessionTeam,
      cli: row.cli ?? current.cli,
      updatedAt: row.updatedAt > 0 ? row.updatedAt : current.updatedAt,
      pinned: row.pinned,
      sortOrder: row.sortOrder,
      archived: row.archived,
      purpose: row.purpose,
      workflowId: row.workflowId,
      protocol: (row.isAcp || current.isAcp)
          ? AgentProtocol.acp
          : AgentProtocol.tui,
    );
  }

  Future<List<AppSession>> sessionsForWorkspaceReady(String workspaceId) async {
    await ensureSessionsForWorkspace(workspaceId);
    return sessionsForWorkspace(
      state.workspaces.where((w) => w.workspaceId == workspaceId).firstOrNull ??
          Workspace(workspaceId: workspaceId, folders: const [], createdAt: 0),
      state.sessions,
    );
  }

  /// Loads and caches a session document. Concurrent callers for the same
  /// session id share one read. Returns the full document, or `null` when it
  /// cannot be loaded.
  Future<AppSession?> hydrateSessionDocument(
    String workspaceId,
    String sessionId,
  ) {
    final repo = _sessionRepository;
    final id = sessionId.trim();
    final ws = workspaceId.trim();
    if (repo == null || id.isEmpty || ws.isEmpty) {
      return Future<AppSession?>.value();
    }
    if (_dataStore.sessionHasDocument(id)) {
      final cached = state.sessions.where((s) => s.sessionId == id).firstOrNull;
      if (cached != null) return Future<AppSession?>.value(cached);
    }
    return _documentHydrationInFlight.putIfAbsent(id, () {
      final future = _loadSessionDocument(repo, ws, id);
      future.whenComplete(() {
        if (identical(_documentHydrationInFlight[id], future)) {
          _documentHydrationInFlight.remove(id);
        }
      }).ignore();
      return future;
    });
  }

  Future<AppSession?> _loadSessionDocument(
    SessionRepository repo,
    String ws,
    String id,
  ) async {
    final full = await repo.loadSession(ws, id);
    if (full == null || isClosed) return null;
    _dataStore.markSessionDocument(id);
    _emitSnapshot(
      _dataStore.mergeLoadedSession(current: stateSnapshot(), session: full),
    );
    final tab = _tabStore.getOpenTabBySessionId(id);
    if (tab != null) tab.persistedSession = full;
    return full;
  }

  Future<void> _hydrateWorkspaceSessions(
    SessionRepository repo,
    String workspaceId,
  ) async {
    final sessions = await _dataStore.loadSessionListForWorkspace(
      repo,
      workspaceId,
    );
    if (isClosed) return;
    _emitSnapshot(
      _dataStore.mergeWorkspaceSessions(
        current: stateSnapshot(),
        workspaceId: workspaceId,
        workspaceSessions: sessions,
      ),
    );
  }

  /// Updates persisted-index mirrors in state and recomputes team-scoped sidebar lists.
  void ingestWorkspaceSessionSnapshot({
    required List<Workspace> workspaces,
    required List<AppSession> sessions,
  }) {
    _emitSnapshot(
      _dataStore.deriveSnapshot(workspaces: workspaces, sessions: sessions),
    );
  }

  /// Patches one [Workspace] in the snapshot in memory (no disk rescan).
  ///
  /// Prefer after a targeted workspace-manifest mutation (e.g. member
  /// placement saves) — [loadWorkspaceData] rescans every workspace and
  /// session on disk. Sessions are unaffected by manifest-only edits, so a
  /// full reload buys nothing here.
  @override
  void patchWorkspace(Workspace updated) {
    _emitSnapshot(_dataStore.snapshotWithWorkspace(stateSnapshot(), updated));
  }

  /// Replaces [workspace] and its sessions from a targeted mutation (e.g.
  /// remapWorkspaceTarget) in memory; no disk rescan.
  void patchWorkspaceAndSessions(
    Workspace workspace,
    List<AppSession> sessions,
  ) {
    _emitSnapshot(
      _dataStore.snapshotWithWorkspaceAndSessions(
        ChatDataSnapshot(
          workspaces: state.workspaces,
          sessions: state.sessions,
          visibleWorkspaces: state.visibleWorkspaces,
          visibleSessions: state.visibleSessions,
        ),
        workspace: workspace,
        sessions: sessions,
      ),
    );
  }

  Future<AppSession> createSession(
    String workspaceId,
    SessionRepository repo, {
    String sessionTeamId = '',
    List<TeamMemberConfig> rosterMembers = const [],
    Map<String, AgentId> memberClis = const {},
    TeamProfile? team,
    AgentId? cli,
    String? workingDirectory,
    String? fixedSessionId,
  }) async {
    final trimmedTeam = sessionTeamId.trim();
    final resolvedClis = trimmedTeam.isEmpty
        ? const <String, AgentId>{}
        : memberClis.isNotEmpty
        ? memberClis
        : team != null
        ? resolveSessionMemberCliLocks(
            team: team,
            rosterMembers: rosterMembers,
            globalPresets: _lifecycle.globalPresets,
          )
        : throw ArgumentError(
            'Team session create requires memberClis or team',
          );
    final session = await _dataStore.createSession(
      workspaceId,
      repo,
      sessionTeamId: sessionTeamId,
      rosterMembers: rosterMembers,
      memberClis: resolvedClis,
      cli: cli,
      workingDirectory: workingDirectory,
      fixedSessionId: fixedSessionId,
    );
    _dataStore.markSessionDocument(session.sessionId);
    _emitSnapshot(_dataStore.appendSession(stateSnapshot(), session));
    onSessionCreated?.call(session);
    return session;
  }

  Future<SessionOpenStatus> requestCreateAndOpenSession(
    SessionCreateRequest request,
  ) => _launchService.requestCreateAndOpenSession(request);

  /// Starts the CLI for a create that staged the tab with `scheduleConnect`
  /// false. No-ops when that create did not defer a connect.
  Future<void> enqueueDeferredCreateConnect(String sessionId) async {
    await _launchService.enqueueDeferredCreateConnect(sessionId);
  }

  /// Drops a deferred create connect so a failed worktree gate never starts
  /// the CLI.
  void discardDeferredCreateConnect(String sessionId) {
    _launchService.discardDeferredCreateConnect(sessionId);
  }

  /// Creates (or reuses) the workspace for [primaryPath], seeds a first session,
  /// reloads workspace data, and returns the workspace id so callers can navigate
  /// straight to the new workspace.
  Future<String> createWorkspaceWithFirstSession(
    List<WorkspaceFolder> folders,
    SessionRepository repo, {
    String sessionTeamId = '',
    List<TeamMemberConfig> rosterMembers = const [],
    Map<String, AgentId> memberClis = const {},
    TeamProfile? team,
    String display = '',
    bool allowDuplicate = false,
    LaunchProfileRepository? identityRepository,
  }) async {
    final result = await _dataStore.createWorkspaceWithFirstSession(
      stateSnapshot(),
      folders,
      repo,
      sessionTeamId: sessionTeamId,
      rosterMembers: rosterMembers,
      memberClis: memberClis,
      team: team,
      globalPresets: _lifecycle.globalPresets,
      display: display,
      allowDuplicate: allowDuplicate,
      identityRepository: identityRepository,
    );
    _emitSnapshot(result.snapshot);
    for (final session in result.snapshot.sessions) {
      if (session.workspaceId == result.workspaceId) {
        onSessionCreated?.call(session);
      }
    }
    return result.workspaceId;
  }

  Future<void> addWorkspaceDirectory(
    SessionRepository repo,
    Workspace workspace,
    WorkspaceFolder folder,
  ) async {
    final snap = await _dataStore.addWorkspaceDirectory(
      stateSnapshot(),
      repo,
      workspace,
      folder,
    );
    if (snap != null) _emitSnapshot(snap);
  }

  Future<void> updateWorkspaceMetadata(
    SessionRepository repo,
    String workspaceId, {
    String? display,
    String? defaultProfileId,
    bool? rootSandboxEnvOptIn,
    bool? injectSessionSshMcp,
  }) async {
    final snap = await _dataStore.updateWorkspaceMetadata(
      stateSnapshot(),
      repo,
      workspaceId,
      display: display,
      defaultProfileId: defaultProfileId,
      rootSandboxEnvOptIn: rootSandboxEnvOptIn,
      injectSessionSshMcp: injectSessionSshMcp,
    );
    if (snap != null) _emitSnapshot(snap);
  }

  Future<void> applyWorkspaceIcon(
    SessionRepository repo,
    String workspaceId,
    WorkspaceIconRef icon,
  ) async {
    final snap = await _dataStore.applyWorkspaceIcon(
      stateSnapshot(),
      repo,
      workspaceId,
      icon,
    );
    if (snap != null) _emitSnapshot(snap);
  }

  Future<void> importCustomWorkspaceIcon(
    SessionRepository repo,
    String workspaceId,
    String localSourcePath,
  ) async {
    final snap = await _dataStore.importCustomWorkspaceIcon(
      stateSnapshot(),
      repo,
      workspaceId,
      localSourcePath,
    );
    if (snap != null) _emitSnapshot(snap);
  }

  /// Opens the icon picker and applies the user's choice.
  ///
  /// Returns an error message when custom import fails; otherwise `null`.
  Future<String?> editWorkspaceIcon(
    BuildContext context,
    SessionRepository repo,
    Workspace workspace,
  ) async {
    final result = await showWorkspaceIconPickerDialog(
      context,
      workspace: workspace,
    );
    return switch (result) {
      WorkspaceIconPickerCancelled() => null,
      WorkspaceIconPickerUploadRequested() => _pickAndImportCustomIcon(
        repo,
        workspace.workspaceId,
      ),
      WorkspaceIconPickerCommitted(:final icon) => _applyCommittedIcon(
        repo,
        workspace.workspaceId,
        icon,
      ),
    };
  }

  Future<String?> _pickAndImportCustomIcon(
    SessionRepository repo,
    String workspaceId,
  ) async {
    final result = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: WorkspaceIconStorage.allowedExtensions
          .where((ext) => ext != 'jpeg')
          .toList(growable: false),
    );
    final path = result?.path;
    if (path == null) return null;

    try {
      await importCustomWorkspaceIcon(repo, workspaceId, path);
      return null;
    } on WorkspaceIconImportException catch (error) {
      return error.message;
    }
  }

  Future<String?> _applyCommittedIcon(
    SessionRepository repo,
    String workspaceId,
    WorkspaceIconRef icon,
  ) async {
    await applyWorkspaceIcon(repo, workspaceId, icon);
    return null;
  }

  Future<SessionOpenStatus> requestOpenSession(
    SessionOpenRequest request, {
    LaunchReason reason = LaunchReason.openExisting,
  }) async {
    final session = request.session;
    final hydrated =
        await hydrateSessionDocument(session.workspaceId, session.sessionId) ??
        session;
    return _launchService.requestOpenSession(
      request.withSession(hydrated),
      reason: reason,
      waitForCompletion:
          _awaitPublicLaunchCompletion ||
          !request.connectImmediately ||
          _shouldAwaitLocalTeamLaunch(request),
    );
  }

  bool _shouldAwaitLocalTeamLaunch(SessionOpenRequest request) {
    if (request.team == null) return false;
    final workspace =
        request.workspace ??
        state.workspaces.cast<Workspace?>().firstWhere(
          (item) => item?.workspaceId == request.session.workspaceId,
          orElse: () => null,
        );
    final folders = workspace?.folders ?? request.session.folders;
    return folders.every(
      (folder) => folder.targetId == WorkspaceFolder.localTargetId,
    );
  }

  Future<void> scheduleTeamConfigValidation(TeamProfile team) =>
      _launchService.scheduleTeamConfigValidation(team);

  Future<void> openMemberTab(
    TeamProfile team,
    TeamMemberConfig member, {
    SessionRepository? repo,
    String? workspaceCwd,
    bool scheduleTeamConfigValidation = true,
  }) => _launchService.openMemberTab(
    team,
    member,
    repo: repo,
    workspaceCwd: workspaceCwd,
    scheduleTeamConfigValidation: scheduleTeamConfigValidation,
  );

  Future<void> reconnectSshProfile(String profileId) =>
      _launchService.reconnectSshProfile(profileId);

  Future<void> _tearDownTab(ChatTab tab) async {
    final sessionId = tab.sessionId;
    // Release the pod (history store + registry entry) first; the global cubit
    // sink handles legacy seats and any pods that predate history wiring.
    await disposePod(sessionId);
    onHistorySeatsDispose?.call(sessionId);
    for (final session in tab.sessions) {
      session.dispose();
    }
    _agentAttentionCubit?.clearSession(sessionId);
    _followUpQueue.clearSession(sessionId);
    _askUserAnswerPendingStore?.clearSession(sessionId);
    _agentStatusSeatLookup.clearSession(sessionId);
    _teammateBusMcpGateway.unregisterAgentStatusSession(sessionId);
    await _teamBus.disposeSessionBus(sessionId);
    await tab.disposeBus();
  }

  /// Tears down a session runtime after the bar removed its tab. Idempotent:
  /// a session already removed (e.g. by a prior closeAll) is a no-op.
  Future<void> teardownSession(String sessionId) async {
    final tab = _tabStore.removeSession(sessionId);
    if (tab == null) return;
    _sessionRuntime.maybeStopIdleWatch();
    await _tearDownTab(tab);
    _pushPresenceTarget();
    _presenceCubit?.forgetSession(sessionId);
    _updateSessionActivities();
  }

  /// Registers a staged session runtime (bar presence is handled by the
  /// bridge) and starts the session idle/reclaim watches.
  void registerSessionRuntime(ChatTab tab) {
    _tabStore.registerSession(tab);
    _sessionRuntime.ensureIdleWatch();
  }

  /// Number of open session-backed tabs in [workspaceId] (excludes `local-`
  /// scratch tabs, which have no persisted workspace session).
  int openTabCountForWorkspace(String workspaceId) => _tabStore
      .tabsForWorkspace(workspaceId)
      .where((t) => !t.sessionId.startsWith('local-'))
      .length;

  /// Closes (terminates) every open session belonging to [workspaceId] by
  /// routing the workspace close through the bar and tearing down each
  /// runtime. Idempotent.
  Future<void> closeTabsForWorkspace(String workspaceId) async {
    final port = _workbenchPort;
    if (port != null) {
      // Single teardown path: bar removal fires onTabRemoved →
      // teardownSession per center tab. Do not also loop teardownSession —
      // the port's onTabRemoved already handles each runtime.
      port.closeAll(workspaceId);
    } else {
      // No bar (tests / legacy): tear down each runtime directly.
      for (final id in _tabStore.sessionsForWorkspace(workspaceId)) {
        await teardownSession(id);
      }
    }
    _updateSessionActivities();
  }

  /// Sets Chat vs Terminal center body for an open session tab. The pod owns
  /// the view; `ChatTab.workbenchView` stays in sync during the transition.
  void setSessionWorkbenchView(String sessionId, SessionWorkbenchView view) {
    final pod = podRuntime(sessionId);
    if (pod != null && pod.state.view == view) {
      // Already the active view — still reconcile the transition copy on the
      // tab so tab reads (e.g. the view toggle) agree with the pod.
      _syncTabWorkbenchView(sessionId, view);
      return;
    }
    setPodView(sessionId, view);
    if (view == SessionWorkbenchView.chat) {
      onSessionHistoryStale?.call(sessionId);
    }
    if (view == SessionWorkbenchView.terminal) {
      final tab = _tabStore.getOpenTabBySessionId(sessionId);
      final memberId = tab?.selectedMemberId ?? '';
      if (memberId.trim().isNotEmpty) {
        unawaited(ensureMemberTerminalForView(sessionId, memberId));
      }
    }
  }

  /// SessionLaunchHost port: the pod owns the per-session chat/terminal view.
  /// Keeps [ChatTab.workbenchView] in sync so tab reads (view toggle) agree
  /// with the pod — including connects that force Terminal via this port.
  @override
  void setPodView(String sessionId, SessionWorkbenchView view) {
    ensurePodRuntime(sessionId).setView(view);
    _syncTabWorkbenchView(sessionId, view);
    // Bump podViewVersion so widgets reading ChatTab.workbenchView (or using
    // context.select on pod state through ChatCubit) stay in sync without the
    // removed stateVersion catch-all.
    if (!isClosed) {
      emit(state.copyWith(podViewVersion: state.podViewVersion + 1));
    }
  }

  void _syncTabWorkbenchView(String sessionId, SessionWorkbenchView view) {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab != null && tab.workbenchView != view) {
      tab.workbenchView = view;
    }
  }

  /// SessionLaunchHost port: pod-phase concurrency gate.
  @override
  bool isSessionConnecting(String sessionId) =>
      podRuntime(sessionId)?.state.phase.isLaunching ?? false;

  @override
  bool get hasConnectingSession =>
      _materializingInFlight ||
      _pods.values.any((p) => p.state.phase.isLaunching);

  @override
  bool get isMaterializingInFlight => _materializingInFlight;

  @override
  void setMaterializingInFlight(bool value) {
    _materializingInFlight = value;
  }

  /// Shows the new-chat landing for [workspaceId] without closing open tabs.
  ///
  /// The bar owns the landing surface ([WorkbenchCubit.enterLanding]); this
  /// routes through the port so the workbench is the single source of
  /// presence/active. When the port is not yet wired (tests), the landing is
  /// left to the bar caller.
  void enterNewChat(
    String workspaceId, {
    String? initialText,
    String? referencedSessionId,
  }) {
    _workbenchPort?.enterLanding(
      workspaceId,
      initialText: initialText,
      referencedSessionId: referencedSessionId,
    );
  }

  void syncTeam(TeamProfile team) {
    final tab = _activeTab;
    final members = tab?.persistedSession == null
        ? runtimeRosterMembers(team)
        : sessionRosterMembers(tab!.persistedSession!, team);
    if (members.isEmpty) {
      if (tab != null) assignSelectedMember(tab, '');
      return;
    }
    if (members.any((m) => m.id == tab?.selectedMemberId)) return;
    if (tab != null) assignSelectedMember(tab, _tabStore.defaultMemberId(team));
  }

  void _syncActiveWorkspaceScope(String tabScopeId) {
    if (_tabStore.activeWorkspaceId == tabScopeId) return;
    _tabStore.setActiveWorkspaceId(tabScopeId);
    _pushPresenceTarget();
  }

  @override
  void assignSelectedMember(ChatTab tab, String memberId) {
    if (tab.selectedMemberId == memberId) return;
    tab.selectedMemberId = memberId;
    _bumpMemberSelection();
  }

  @override
  void selectMember(String memberId, {String? tabScopeId}) {
    if (tabScopeId != null && tabScopeId.isNotEmpty) {
      _syncActiveWorkspaceScope(tabScopeId);
    }
    final tab = _activeTab;
    if (tab == null) return;
    assignSelectedMember(tab, memberId);
    if (tab.workbenchView == SessionWorkbenchView.terminal) {
      unawaited(ensureMemberTerminalForView(tab.sessionId, memberId));
    }
  }

  /// Emits the [ChatState.memberSelectionVersion] bump so widgets deriving the
  /// member highlight from [ChatTab.selectedMemberId] rebuild.
  void _bumpMemberSelection() {
    if (!isClosed) {
      emit(
        state.copyWith(
          memberSelectionVersion: state.memberSelectionVersion + 1,
        ),
      );
    }
  }

  /// Whether the member's PTY is up (spawning through running).
  ///
  /// [memberId] is the shell key (`shells` / History `shellMemberId`),
  /// not only the active workspace tab.
  bool isMemberRunning({required String sessionId, required String memberId}) {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    final shell = tab?.shells[memberId];
    return shell?.isRunning ?? false;
  }

  /// Whether any terminal of the session's open tab is up (spawning/running).
  bool isSessionRunning(String sessionId) =>
      _tabStore.getOpenTabBySessionId(sessionId)?.isRunning ?? false;

  Future<void> launchAllMembers(
    TeamProfile team, {
    SessionRepository? repo,
    String? workspaceCwd,
  }) => _launchService.launchAllMembers(
    team,
    repo: repo,
    workspaceCwd: workspaceCwd,
  );

  String selectedMemberName(TeamProfile team) {
    final id = activeTab?.selectedMemberId ?? '';
    final session = activeTab?.persistedSession;
    final members = session == null
        ? runtimeRosterMembers(team)
        : sessionRosterMembers(session, team);
    for (final m in members) {
      if (m.id == id) return m.name;
    }
    return members.isEmpty ? 'member' : members.first.name;
  }

  TerminalSession? ensureSession(TeamProfile team) =>
      _launchService.ensureSession(team);

  Future<void> connectWorkspaceSession(
    SessionConnectRequest request, {
    SessionRepository? repo,
  }) => _launchService.connectWorkspaceSession(request, repo: repo);

  /// Rebuilds and replays the connect request for a failed/disconnected
  /// session — used by the launch-failure banner's Retry action.
  ///
  /// [firstPrompt] is the lazy attach-then-send path: a terminal-less ACP seat
  /// with no runtime passes the message it is about to send so the cubit can
  /// display it immediately and dispatch it as soon as the handshake settles
  /// (skipping the launch-time history reconcile that would otherwise own the
  /// update stream).
  Future<void> retrySessionLaunch(
    String sessionId, {
    String? firstPrompt,
  }) async {
    final id = sessionId.trim();
    if (id.isEmpty) return;
    final tab = _tabStore.getOpenTabBySessionId(id);
    AppSession? session;
    for (final s in state.sessions) {
      if (s.sessionId == id) {
        session = s;
        break;
      }
    }
    session ??= tab?.persistedSession;
    if (session == null) return;

    TeamProfile? team;
    final teamId = session.sessionTeam.trim();
    if (teamId.isNotEmpty) {
      team = await teamProfileById(teamId);
    }

    final request = buildRetryExistingSessionConnect(
      session: session,
      selectedMemberId: tab?.selectedMemberId ?? '',
      team: team,
    );
    if (request == null) {
      AppLogger.instance.w(
        'retrySessionLaunch: no team profile for team session $id '
        '(teamId=${teamId.isEmpty ? "?" : teamId})',
      );
      return;
    }
    final prompt = firstPrompt?.trim() ?? '';
    await requestOpenSession(
      SessionOpenRequest(
        session: request.session,
        workspace: request.workspace,
        team: request.team,
        member: request.member,
        repo: _sessionRepository,
        preserveWorkbenchView: request.preserveWorkbenchView,
        firstPrompt: prompt.isEmpty ? null : prompt,
      ),
      reason: LaunchReason.retry,
    );
    if (isClosed) return;
    // The completion-aware open above waits for the requested member's launch
    // work; retain this settle guard for retries that finish through a
    // terminal lifecycle callback.
    await awaitSessionConnectSettle(
      isConnecting: () => isSessionConnecting(id),
      isClosed: () => isClosed,
    );
  }

  void disconnectSession() {
    final tab = activeTab;
    final sessionId = tab?.sessionId;
    _launchService.disconnectSession();
    if (sessionId != null && sessionId.isNotEmpty) {
      onSessionHistoryStale?.call(sessionId);
    }
  }

  /// Disconnects [memberId] for [sessionId] (any open tab). Prefer this over
  /// [disconnectSession] when the target is not the active tab's selection
  /// (e.g. Resource Manager kill).
  void disconnectMemberShell(String sessionId, String memberId) {
    _launchService.disconnectMemberShell(sessionId, memberId);
    if (sessionId.trim().isNotEmpty) {
      onSessionHistoryStale?.call(sessionId);
    }
  }

  void discardMemberTerminal(String sessionId, String memberId) =>
      _launchService.discardMemberTerminal(sessionId, memberId);

  /// Reclaims an ACP seat (any open tab) for [sessionId]: closes the runtime
  /// cubit, which persists the transcript/agent session and kills the agent
  /// process. Used by Resource Manager kill for `acp:` bindings.
  Future<void> discardAcpSeat(String sessionId, String memberId) =>
      _launchService.discardAcpSeat(sessionId, memberId);

  /// Closes the personal ACP runtime for [sessionId] and marks it reclaimed so
  /// the next attach spawns a fresh agent (used when a model/provider switch
  /// must restart the seat).
  Future<void> discardPersonalAcpRuntime(String sessionId) =>
      _launchService.discardPersonalAcpRuntime(sessionId);

  Future<void> ensureMemberTerminalForView(String sessionId, String memberId) =>
      _launchService.ensureMemberTerminalForView(sessionId, memberId);

  bool isMemberTerminalReclaimed(String sessionId, String memberId) =>
      _tabStore
          .getOpenTabBySessionId(sessionId)
          ?.reclaimedMemberIds
          .contains(memberId) ??
      false;

  Future<void> restartWorkspaceSession(
    SessionConnectRequest request, {
    SessionRepository? repo,
  }) => _launchService.restartWorkspaceSession(request, repo: repo);

  @override
  Future<void> renameSession(
    SessionRepository repo,
    String sessionId,
    String newName,
  ) async {
    await repo.renameSession(sessionId, newName);
    final sessions = state.sessions.map((s) {
      if (s.sessionId == sessionId) return s.copyWith(display: newName);
      return s;
    }).toList();
    for (final tab in _tabStore.openTabs) {
      if (tab.sessionId == sessionId) {
        tab.info = tab.info.copyWith(title: newName);
      }
    }
    _emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
      base: state.copyWith(sessions: sessions),
    );
  }

  Future<void> setAcpPermission(
    SessionRepository repo,
    String sessionId, {
    String? memberId,
    required LaunchSecurityPolicy policy,
  }) async {
    final updated = await repo.updateAcpPermission(
      sessionId,
      memberId: memberId,
      policy: policy,
    );
    if (updated != null) replaceSessionSnapshot(updated);
  }

  /// Duplicates a Simple session (launch identity + CLI history fork).
  ///
  /// [newDisplayTitle] is resolved by the caller so l10n stays out of the
  /// cubit. Throws [StateError] while the source session still has a live
  /// terminal or pending connects — copying a live transcript risks torn
  /// JSONL appends and corrupt SQLite WAL snapshots.
  Future<AppSession> duplicateSession(
    SessionRepository repo,
    String sourceSessionId, {
    required String newDisplayTitle,
  }) async {
    final tab = _tabStore.getOpenTabBySessionId(sourceSessionId);
    if (tab != null &&
        (tab.isRunning || tab.membersPendingConnect.isNotEmpty)) {
      throw StateError('Cannot duplicate a running session');
    }
    final created = await repo.duplicateSession(
      sourceSessionId,
      display: newDisplayTitle,
    );
    final sessions = [...state.sessions, created];
    _emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
      base: state.copyWith(sessions: sessions),
    );
    onSessionCreated?.call(created);
    return created;
  }

  void _setRewindForkInProgress(String sessionId, bool value) {
    if (isClosed) return;
    if (state.rewindForkInProgress.contains(sessionId) == value) return;
    final sessions = Set<String>.of(state.rewindForkInProgress);
    if (value) {
      sessions.add(sessionId);
    } else {
      sessions.remove(sessionId);
    }
    emit(state.copyWith(rewindForkInProgress: sessions));
  }

  void _publishRewindHistory(String sessionId) {
    if (isClosed || sessionId.isEmpty) return;
    final generations = Map<String, int>.of(state.rewindHistoryGenerations);
    generations[sessionId] = (generations[sessionId] ?? 0) + 1;
    emit(state.copyWith(rewindHistoryGenerations: generations));
  }

  /// Versions of every user message on this seat.
  Future<SeatBranches> loadSeatBranches({
    required AppSession session,
    required String memberId,
  }) => _rewindController.loadBranches(session: session, memberId: memberId);

  /// Restore the branch that [commit] belongs to, then relaunch the seat.
  Future<void> switchSeatVersion({
    required String sessionId,
    required String memberId,
    required String commit,
  }) => _rewindController.switchVersion(
    sessionId: sessionId,
    memberId: memberId,
    commit: commit,
  );

  /// Restore the turn before [userMessageId] and resend [text].
  ///
  /// The new turn checkpoints as a sibling of the edited one, so the previous
  /// version stays on the other branch.
  Future<void> editSeatTurn({
    required String sessionId,
    required String memberId,
    required String userMessageId,
    required String text,
    void Function(EditPhase phase)? onPhase,
    bool Function()? aborted,
  }) => _rewindController.editTurn(
    sessionId: sessionId,
    memberId: memberId,
    userMessageId: userMessageId,
    text: text,
    onPhase: onPhase,
    aborted: aborted,
  );

  /// Runs one [SeatEditCoordinator] transaction against the real rewind path.
  Future<void> _runSeatEdit({
    required String sessionId,
    required String memberId,
    required String userMessageId,
    required String text,
    required void Function(EditPhase phase) onPhase,
    required bool Function() aborted,
  }) => editSeatTurn(
    sessionId: sessionId,
    memberId: memberId,
    userMessageId: userMessageId,
    text: text,
    onPhase: onPhase,
    aborted: aborted,
  );

  /// Waits for the seat's post-rewind connect to settle before delivering.
  ///
  /// Bounded: a stuck launch must not hang the edit; the delivery then fails
  /// the normal way and the caller rolls back.
  Future<void> _awaitSeatReady(
    String sessionId, {
    Duration cap = const Duration(seconds: 20),
  }) async {
    final deadline = DateTime.now().add(cap);
    while (!isClosed && isSessionConnecting(sessionId)) {
      if (DateTime.now().isAfter(deadline)) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<HistoryContinueSubmitResult> _deliverEditedMessage({
    required String sessionId,
    required String memberId,
    required String message,
    String? userIdForEdit,
  }) {
    // A terminal-less ACP seat has no PTY and no mailbox: the operator
    // history-continue path would report "unconfirmed" without ever sending.
    // The seat-aware dispatcher routes ACP seats into their runtime cubit.
    return _deliverFollowUpAtSeat(
      followUpSeatKey(sessionId, memberId),
      message,
      origin: SendOrigin.edit,
      replacesMessageId: userIdForEdit,
    );
  }

  /// Copy [commit] into a new personal session. Does not stop the source.
  Future<AppSession?> forkSeatFrom({
    required String sessionId,
    required String memberId,
    required String commit,
  }) => _rewindController.forkFrom(
    sessionId: sessionId,
    memberId: memberId,
    commit: commit,
  );

  bool rewindActionsAllowed(AppSession session, String memberId) {
    return _rewindPolicy
        .evaluate(
          session: session,
          memberId: memberId,
          cli: _cliForRewindSeat(session, memberId),
          acp: isAcpChatSession(session) || isAcpChatSeat(session, memberId),
        )
        .allowed;
  }

  AppSession? _sessionForRewind(String sessionId) {
    for (final session in state.sessions) {
      if (session.sessionId == sessionId) return session;
    }
    return _tabStore.getOpenTabBySessionId(sessionId)?.persistedSession;
  }

  AgentId _cliForRewindSeat(AppSession session, String memberId) {
    if (session.isSimple) {
      final pinned = session.cli;
      return pinned ?? _cliForPtySeat(session, memberId);
    }
    return _cliForPtySeat(session, memberId);
  }

  // ----- SeatRewindHost -----

  @override
  bool get rewindIsClosed => isClosed;

  @override
  AppSession? rewindSessionFor(String sessionId) =>
      _sessionForRewind(sessionId);

  @override
  AgentId rewindCliFor(AppSession session, String memberId) =>
      _cliForRewindSeat(session, memberId);

  @override
  bool rewindIsAcp(AppSession session, String memberId) =>
      isAcpChatSession(session) || isAcpChatSeat(session, memberId);

  @override
  SeatProcess rewindSeatProcess(AppSession session, String memberId) =>
      _CubitSeatProcess(this, session, memberId);

  @override
  ForkSessionCreator rewindForkCreator(
    SessionRepository repo,
    String fixedSessionId,
  ) => _CubitForkSessionCreator(
    cubit: this,
    repo: repo,
    fixedSessionId: fixedSessionId,
  );

  @override
  SessionRepository? get rewindRepository => _sessionRepository;

  @override
  Iterable<AppSession> get rewindSessions => state.sessions;

  @override
  Future<void> rewindAwaitSeatReady(String sessionId) =>
      _awaitSeatReady(sessionId);

  @override
  Future<bool> rewindDeliverEdited({
    required String sessionId,
    required String memberId,
    required String message,
  }) async {
    final debug = debugDeliverEditedMessage;
    final result = debug != null
        ? await debug(
            sessionId: sessionId,
            memberId: memberId,
            message: message,
          )
        : await _deliverEditedMessage(
            sessionId: sessionId,
            memberId: memberId,
            message: message,
            userIdForEdit: _seatEdits[sessionId]?.operation?.messageId,
          );
    return result.ok;
  }

  @override
  Future<AppSession?> rewindHydrate(String workspaceId, String sessionId) =>
      hydrateSessionDocument(workspaceId, sessionId);

  @override
  void rewindSetInProgress(String sessionId, bool value) =>
      _setRewindForkInProgress(sessionId, value);

  @override
  void rewindPublishHistory(String sessionId) =>
      _publishRewindHistory(sessionId);

  @override
  void rewindMarkHistoryStale(String sessionId) =>
      onSessionHistoryStale?.call(sessionId);

  /// Compose-landing / inject path: rename untitled session from first prompt.
  Future<void> applyFirstPromptTitle(
    String sessionId,
    String firstPrompt, {
    bool allowTeamGeneration = false,
  }) => _launchService.applyFirstPromptTitle(
    sessionId,
    firstPrompt,
    allowTeamGeneration: allowTeamGeneration,
  );

  /// Automation / explicit path: name an untitled session.
  Future<void> applySessionTitle(String sessionId, String title) =>
      _launchService.applySessionTitle(sessionId, title);

  Future<void> touchSession(String sessionId) async {
    final repo = _sessionRepository;
    if (repo == null) return;
    final updated = await repo.touchSession(sessionId);
    if (updated != null) replaceSessionSnapshot(updated);
  }

  /// Persists a same-CLI preset for Simple identity or a team member override.
  ///
  /// Returns false when [preset.cli] does not match [lockedCli] (no disk write).
  Future<bool> setSessionContinuePreset({
    required String sessionId,
    required CliPreset preset,
    String? memberId,
    required AgentId lockedCli,
  }) async {
    final repo = _sessionRepository;
    if (repo == null) return false;
    final session = _continueOverridesController.sessionIn(
      state.sessions,
      sessionId,
    );
    if (session == null) return false;
    final patched = _continueOverridesController.patchPreset(
      session: session,
      preset: preset,
      memberId: memberId,
      lockedCli: lockedCli,
    );
    if (patched == null) return false;
    await _continueOverridesController.persistPreset(
      repo: repo,
      patched: patched,
      memberId: memberId,
    );
    replaceSessionSnapshot(patched);
    _syncTabPersistedSession(patched);
    return true;
  }

  /// Persists manual provider/model/effort for Simple identity (clears preset).
  ///
  /// Returns false when the session is not Simple or missing.
  Future<bool> setSessionContinueCustom({
    required String sessionId,
    required String provider,
    required String model,
    required String effort,
  }) async {
    final repo = _sessionRepository;
    if (repo == null) return false;
    final session = _continueOverridesController.sessionIn(
      state.sessions,
      sessionId,
    );
    if (session == null) return false;
    final patched = _continueOverridesController.patchCustom(
      session: session,
      provider: provider,
      model: model,
      effort: effort,
    );
    if (patched == null) return false;
    await _continueOverridesController.persistCustom(
      repo: repo,
      patched: patched,
    );
    replaceSessionSnapshot(patched);
    _syncTabPersistedSession(patched);
    return true;
  }

  /// Keeps [ChatTab.persistedSession] (used by restart / member reconnect)
  /// in sync with continue-chrome edits without dropping launch-time fields
  /// (native resume ids, launchState) that only exist on the tab cache.
  void _syncTabPersistedSession(AppSession patched) {
    final tab = _tabStore.getOpenTabBySessionId(patched.sessionId);
    final cached = tab?.persistedSession;
    if (tab == null || cached == null) return;
    tab.persistedSession = SessionContinueOverridesController.mergeOntoTabCache(
      cached: cached,
      patched: patched,
    );
  }

  /// Persists a manual session arrangement. [orderedSessionIds] is the new
  /// top-to-bottom order (used by [AppSessionSort.manual]).
  Future<void> reorderSessions(List<String> orderedSessionIds) async {
    final repo = _sessionRepository;
    if (repo == null) return;
    // Optimistic: stamp the new sortOrder in memory and emit immediately so the
    // list stays where the user dropped it, then persist on disk in the
    // background. Awaiting the per-file writes + a full reload first made the
    // row snap back, then jump once persistence finished (~1-2s later).
    final orderById = <String, int>{
      for (var i = 0; i < orderedSessionIds.length; i++)
        orderedSessionIds[i]: i + 1,
    };
    final sessions = [
      for (final s in state.sessions)
        orderById.containsKey(s.sessionId)
            ? s.copyWith(sortOrder: orderById[s.sessionId])
            : s,
    ];
    _emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
      base: state.copyWith(sessions: sessions),
    );
    await repo.reorderSessions(orderedSessionIds);
  }

  Future<void> toggleSessionPin(String sessionId) async {
    final repo = _sessionRepository;
    if (repo == null) return;
    final updated = await repo.toggleSessionPin(sessionId);
    if (updated != null) replaceSessionSnapshot(updated);
  }

  Future<void> archiveSession(String sessionId) async {
    final repo = _sessionRepository;
    if (repo == null) return;
    final updated = await repo.setSessionArchived(sessionId, true);
    if (updated != null) replaceSessionSnapshot(updated);
  }

  Future<void> unarchiveSession(String sessionId) async {
    final repo = _sessionRepository;
    if (repo == null) return;
    final updated = await repo.setSessionArchived(sessionId, false);
    if (updated != null) replaceSessionSnapshot(updated);
  }

  Future<void> deleteSession(SessionRepository repo, String sessionId) async {
    final session = state.sessions
        .where((s) => s.sessionId == sessionId)
        .firstOrNull;
    // Pure side-channel: notify lifecycle consumers before teardown starts.
    if (session != null) {
      EventPublisher.instance.dispatchSessionLifecycle(
        SessionLifecycleEvent.sessionClosed(
          sessionId: sessionId,
          workspaceId: session.workspaceId,
          timestamp: DateTime.now(),
        ),
      );
    }
    composeDraftCache.clearSessionDraft(sessionId);
    if (session != null) {
      await composeDraftCache.clearSessionPersistent(
        session.workspaceId,
        sessionId,
        storage: _storage,
      );
    }
    final sessions = state.sessions
        .where((s) => s.sessionId != sessionId)
        .toList();
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    final port = _workbenchPort;
    if (tab != null) {
      _sessionRuntime.maybeStopIdleWatch();
      if (port != null) {
        // Bar removal fires onTabRemoved → teardownSession (removes the runtime
        // and disposes it); the bar recomputes center-active.
        port.onSessionTabClosed(tab.workspaceId, sessionId);
      } else {
        await _tearDownTab(tab);
        _tabStore.removeSession(sessionId);
      }
    }
    if (session != null && port != null) {
      port.onSessionDeleted(session.workspaceId, sessionId);
    }
    _updateSessionActivities();
    _emitSnapshot(
      _dataStore.deriveSnapshot(
        workspaces: state.workspaces,
        sessions: sessions,
      ),
      base: state,
    );
    _emitSnapshot(
      await _dataStore.deleteSessionRecord(stateSnapshot(), repo, sessionId),
    );
    if (session != null) {
      await _automationRepository.disableForSession(
        session.workspaceId,
        sessionId,
      );
      _notifyAutomationsChanged();
      onSessionRemoved?.call(session.workspaceId, sessionId);
    }
  }

  Future<Workspace> cloneWorkspace(
    SessionRepository repo,
    String sourceWorkspaceId, {
    String? display,
    List<TeamMemberConfig> rosterMembers = const [],
  }) async {
    final result = await _dataStore.cloneWorkspace(
      stateSnapshot(),
      repo,
      sourceWorkspaceId,
      display: display,
      rosterMembers: rosterMembers,
    );
    _emitSnapshot(result.snapshot);
    for (final session in result.snapshot.sessions) {
      if (session.workspaceId == result.workspace.workspaceId) {
        onSessionCreated?.call(session);
      }
    }
    return result.workspace;
  }

  Future<void> deleteWorkspace(
    SessionRepository repo,
    String workspaceId,
  ) async {
    Workspace? workspace;
    for (final p in state.workspaces) {
      if (p.workspaceId == workspaceId) {
        workspace = p;
        break;
      }
    }
    if (workspace == null) return;
    composeDraftCache.clearLandingDraft(workspaceId);
    for (final sid in workspace.sessionIds.toList()) {
      await deleteSession(repo, sid);
    }
    await _automationRepository.removeWorkspace(workspaceId);
    _notifyAutomationsChanged();
    _emitSnapshot(
      await _dataStore.deleteWorkspaceRecord(
        stateSnapshot(),
        repo,
        workspaceId,
      ),
    );
  }

  void addSystemMessage(String content) {
    final target = currentSession;
    target?.write('\r\n[system] $content\r\n');
  }

  bool hasTeamBusResources(String sessionId) =>
      _teamBus.hasTeamBusResources(sessionId);

  @visibleForTesting
  Uri? teammateBusMcpEndpointForSession(String sessionId) =>
      _teamBus.teammateBusMcpEndpointForSession(sessionId);

  @override
  Future<void> close() async {
    if (isClosed) return;
    for (final controller in _seatEdits.values) {
      controller.dispose();
    }
    _seatEdits.clear();
    await _agentAttentionSub?.cancel();
    _agentAttentionSub = null;
    _sessionRuntime.disposeIdleWatch();
    final busDisposals = <Future<void>>[];
    for (final tab in _tabStore.openTabs) {
      busDisposals.add(_tearDownTab(tab));
    }
    await Future.wait(busDisposals);
    await _teammateBusMcpGateway.dispose();
    _tabStore.clear();
    _podRegistry.dispose();
    await _operatorMailboxQueued.close();
    await _rewindPlaneSub.cancel();
    await super.close();
  }
}

/// Minimal [ChangeNotifier] for the pod registry. Kept private so the only
/// trigger is [ChatCubit.ensurePodRuntime] / [ChatCubit.disposePod].
///
/// Notification is deferred to a microtask: pods are also seeded from
/// build-time selectors (sidebar phase reads), and a synchronous notify would
/// make listeners call `setState` during build.
final class _PodRegistry extends ChangeNotifier {
  bool _disposed = false;
  bool _bumpScheduled = false;

  void bump() {
    if (_disposed || _bumpScheduled) return;
    _bumpScheduled = true;
    scheduleMicrotask(() {
      _bumpScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}


class _NoopSendSessionPort implements SendSessionPort {
  const _NoopSendSessionPort();

  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {}
}


class _OperatorResultChannel implements SendChannel {
  _OperatorResultChannel(this._deliver);

  final Future<HistoryContinueSubmitResult> Function(SendTransaction) _deliver;

  @override
  SendChannelKind get kind => SendChannelKind.pty;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async {
    final result = await _deliver(tx);
    return SendChannelResult(accepted: result.ok, mailId: result.mailId);
  }
}
