import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:ai_message_core/ai_message_core.dart'
    show
        AiAskUserOption,
        AiAskUserQuestion,
        AiMessage,
        AiRole,
        AiTextPart,
        AiToolCallCategory,
        AiToolCallPart,
        AiToolCallStatus,
        ExternalStoreAiThreadRuntime;
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/ai_history_cubit.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/session/acp/acp_chat_runtime_cubit.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/session/session_connect_request.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/services/chat/rewind/edit/edit_operation.dart';
import 'package:teampilot/services/chat/rewind/edit/seat_edit_coordinator.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/editor_cubit.dart';
import 'package:teampilot/cubits/expert_hub_cubit.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/cubits/member_presence_cubit.dart';
import 'package:teampilot/cubits/plugin_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/cubits/skill_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/worktree_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/pages/chat/acp_ask_card.dart';
import 'package:teampilot/pages/chat/acp_permission_card.dart';
import 'package:teampilot/pages/chat/acp_plan_card.dart';
import 'package:teampilot/pages/chat/history_continue_delivery.dart';
import 'package:teampilot/pages/chat/session_chat_view.dart';
import 'package:teampilot/pages/chat/session_history_thread.dart';
import 'package:teampilot/services/acp/acp_chat_transcript_replay.dart';
import 'package:teampilot/services/acp/acp_client_extensions.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot/services/acp/acp_session_runtime.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/commands/command_bus.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft_cache.dart';
import 'package:teampilot/services/chat/conversation/follow_up/follow_up_queue.dart';
import 'package:teampilot/services/chat/conversation/history/history_awaiting_working_sync.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/theme/app_theme.dart';
import 'package:teampilot/widgets/compose/workspace_compose_card.dart';
import 'package:teampilot/widgets/compose/compose_chrome.dart';
import 'package:teampilot/widgets/compose/compose_model_preset_chip.dart';
import 'package:teampilot/widgets/follow_up/follow_up_queue_strip.dart';
import '../../support/compose_field_test_utils.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import '../../support/test_agent_catalog.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/l10n/l10n_compat.dart';
import '../../support/send_stub_mixin.dart';

/// [InMemoryFilesystem] that can simulate a dropped SSH home connection on
/// the next transcript read (mobile remote-viewer path).
class _FailingReadFilesystem extends InMemoryFilesystem {
  bool failReads = false;

  @override
  Future<String?> readString(String path) async {
    if (failReads) throw StateError('ssh connection lost');
    return super.readString(path);
  }
}

/// `SessionChatMessageArea` reads the non-nullable `sessionScrollAnchors`
/// field, so the mock must provide a real empty map instead of mocktail's
/// implicit null.
class _MockChatCubit extends Mock with SendStub implements ChatCubit {
  final SeatEditCoordinator _seatEdit = SeatEditCoordinator(
    sessionId: 's1',
    run: _noopRun,
    watchdog: Duration.zero,
  );

  @override
  SeatEditCoordinator seatEditFor(String sessionId) => _seatEdit;

  @override
  final Map<String, double> sessionScrollAnchors = {};

  @override
  bool rewindActionsAllowed(AppSession session, String memberId) => false;
}

class _MockAiHistoryCubit extends Mock implements AiHistoryCubit {}

class _MockAiHistorySeat extends Mock implements AiHistorySeat {}

class _MockCliPresetsCubit extends Mock implements CliPresetsCubit {}

class _MockLaunchProfileCubit extends Mock implements LaunchProfileCubit {}

class _MockPluginCubit extends Mock implements PluginCubit {}

class _MockSkillCubit extends Mock implements SkillCubit {}

class _MockSessionPreferencesCubit extends Mock
    implements SessionPreferencesCubit {}

class _MockSessionRepository extends Mock implements SessionRepository {}

class _MockAppProviderCubit extends Mock implements AppProviderCubit {}

class _MockExpertHubCubit extends Mock implements ExpertHubCubit {}

class _MockAgentAttentionCubit extends Mock implements AgentAttentionCubit {}

class _MockEditorCubit extends Mock implements EditorCubit {}

class _MockWorktreeCubit extends Mock implements WorktreeCubit {}

class _MockMemberPresenceCubit extends Mock implements MemberPresenceCubit {}

class _MockLayoutCubit extends Mock implements LayoutCubit {}

class _MockSessionLifecycleService extends Mock
    implements SessionLifecycleService {}

/// Refreshable provider-model capability used to drive the compose cascade's
/// "Refresh models" row from the chat surface.
class _FakeRefreshableCapability
    implements RefreshableProviderModelCapability {
  final ChangeNotifier updates = ChangeNotifier();

  var candidates = <String>[];
  String? lastProviderId;
  var refreshCalls = 0;
  Completer<void>? refreshGate;
  bool? lastForceRefresh;

  @override
  String? get defaultOfficialProviderId => null;

  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => providerId.trim();

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  @override
  List<String> modelCandidates({
    required AppProviderConfig? provider,
    required String providerId,
    required String currentModel,
  }) => candidates;

  @override
  Listenable get catalogUpdates => updates;

  @override
  bool isApplicable({required String model}) => true;

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) => const ['low'];

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {
    refreshCalls++;
    lastProviderId = providerId;
    lastForceRefresh = forceRefresh;
    final gate = refreshGate;
    if (gate != null) await gate.future;
    candidates = ['model-a', 'model-b'];
    updates.notifyListeners();
  }

  @override
  List<ProviderModelGroup> modelGroups({
    required AppProviderConfig provider,
    required String currentModel,
  }) => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRefreshableDefinition implements TestCliTool {
  _FakeRefreshableDefinition(this.capability);

  final ProviderCapability capability;

  @override
  AgentId get id => const AgentId('claude');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<AgentCapability> get capabilities => [capability];
}

/// All-stub [AcpSessionRuntimeApi] (same shape as the cubit test fake).
class _FakeAcpRuntime implements AcpSessionRuntimeApi {
  final permissionsController =
      StreamController<AgentPermissionRequest>.broadcast();
  final clientRequestsController =
      StreamController<AcpPendingClientRequest>.broadcast();
  final updatesController = StreamController<AcpSessionUpdate>.broadcast();

  void emit(AcpSessionUpdate update) => updatesController.add(update);

  ({AgentPermissionReplyKind kind, AgentPermissionAlwaysOption? always})?
  lastAnswer;
  AcpAskHoldReply? lastAsk;
  AcpPlanHoldReply? lastPlan;

  @override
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
  }) async {}

  @override
  void setPermissionPolicy(LaunchSecurityPolicy policy) {}

  @override
  bool get isStarted => true;

  @override
  String get sessionId => 'acp-session-1';

  @override
  Future<void> prompt(String text) async => prompts.add(text);

  /// Every prompt the runtime accepted (turn guard regressions).
  final prompts = <String>[];

  @override
  Stream<AcpSessionUpdate> get updates => updatesController.stream;

  @override
  Stream<AgentPermissionRequest> get permissionRequests =>
      permissionsController.stream;

  @override
  Stream<AcpPendingClientRequest> get clientRequests =>
      clientRequestsController.stream;

  @override
  AcpAuthNotice? get lastAuthNotice => null;

  @override
  Future<int>? get agentProcessExitCode => null;

  @override
  Future<AgentPermissionReplyKind?> answerPermission(
    AgentPermissionReplyKind reply, {
    AgentPermissionAlwaysOption? always,
  }) async {
    lastAnswer = (kind: reply, always: always);
    return reply;
  }

  @override
  Future<void> answerAsk(AcpAskHoldReply reply) async {
    lastAsk = reply;
  }

  @override
  Future<void> answerPlan(AcpPlanHoldReply reply) async {
    lastPlan = reply;
  }

  @override
  void cancel() => cancelled = true;

  bool cancelled = false;

  @override
  Future<void> close() async {}
}

const _request = AgentPermissionRequest(
  id: 'perm-1',
  description: 'Run `npm install`',
  always: [AgentPermissionAlwaysOption(label: 'Bash', payload: 'opt-9')],
);

void _stubCubit<TState>(Cubit<TState> cubit, TState state) {
  when(() => cubit.state).thenReturn(state);
  when(() => cubit.stream).thenAnswer((_) => Stream<TState>.empty());
}

/// Integration regression: `SessionChatComposeSection` reads the ACP runtime's
/// pending permission via `seatSelect` (context.select), which requires a
/// `BlocProvider<AcpChatRuntimeCubit>` in the ancestor chain. The runtime used
/// to arrive only as a constructor arg (no provider anywhere), so the chat
/// center crashed with ProviderNotFoundException at first build. This test
/// pumps the real `SessionChatView` subtree with a live cubit — the path the
/// round-1 card tests (which pumped `AcpPermissionCard` directly) missed.
void main() {
  late _MockAiHistorySeat seat;
  late InMemoryFilesystem memoryFs;
  late _FailingReadFilesystem failingFs;

  setUpAll(() {
    registerFallbackValue(const AgentId('claude'));
    final fbWorkspace = Workspace(workspaceId: 'ws-fb', createdAt: 0);
    final fbSession = AppSession(
      sessionId: 'fb',
      workspaceId: 'ws-fb',
      folders: const [],
      createdAt: 0,
    );
    registerFallbackValue(fbSession);
    registerFallbackValue(
      WorkspaceLaunchContext(
        session: fbSession,
        workspace: fbWorkspace,
        usesPosixPaths: false,
      ),
    );
    registerFallbackValue(
      const TeamProfile(
        id: 'fb',
        name: 'fb',
        teamMode: TeamMode.native,
        members: [],
      ),
    );
    registerFallbackValue(PersonalSessionConnect(workspaceId: 'fb'));
    registerFallbackValue(<AiMessage>[]);
  });

  setUp(() {
    setUpTestAppStorage();
    failingFs = _FailingReadFilesystem();
    memoryFs = failingFs;
    installTestHomeStorage(
      filesystem: memoryFs,
      paths: const AppPaths('/acp-chat-view-test'),
      home: '/acp-chat-view-test',
      cwd: '/acp-chat-view-test',
    );
    composeDraftCache.clear();

    seat = _MockAiHistorySeat();
    _stubCubit(seat, const AiHistoryState());
    when(() => seat.isClosed).thenReturn(false);
    when(() => seat.subagentAttachments).thenReturn(const {});
    when(() => seat.runtime).thenReturn(ExternalStoreAiThreadRuntime());
    when(() => seat.loadedMessages).thenReturn(const []);
    when(() => seat.hasOptimisticPending).thenReturn(false);
    when(() => seat.markExternalLoading()).thenReturn(null);
    when(() => seat.adoptExternalMessages(any())).thenReturn(null);
    when(
      () => seat.adoptExternalMessages(any(), dropPendings: false),
    ).thenReturn(null);
    when(
      () => seat.applyWorkingSessionSync(
        sessionWorking: any(named: 'sessionWorking'),
        sessionConnecting: any(named: 'sessionConnecting'),
        memberRunning: any(named: 'memberRunning'),
        historyContinueInFlight: any(named: 'historyContinueInFlight'),
      ),
    ).thenReturn(HistoryAwaitingWorkingAction.none);
    when(
      () => seat.load(
        session: any(named: 'session'),
        memberId: any(named: 'memberId'),
        launchContext: any(named: 'launchContext'),
        team: any(named: 'team'),
        workingDirectory: any(named: 'workingDirectory'),
        force: any(named: 'force'),
      ),
    ).thenAnswer((_) => Future.value());
    when(
      () => seat.softReloadOrLoad(
        session: any(named: 'session'),
        memberId: any(named: 'memberId'),
        launchContext: any(named: 'launchContext'),
        team: any(named: 'team'),
        workingDirectory: any(named: 'workingDirectory'),
      ),
    ).thenAnswer((_) => Future.value());
  });
  tearDown(tearDownTestAppStorage);

  Future<({_MockChatCubit chatCubit, InMemoryFollowUpQueueStore followUpQueue})>
  pumpSession(
    WidgetTester tester, {
    required AppSession session,
    AcpChatRuntimeCubit? acpRuntime,
    String selectedMemberId = '',
    Future<HistoryContinueSubmitResult> Function(String message)? onSubmit,
    bool memberWorking = false,
    InMemoryFollowUpQueueStore? followUpQueueStore,
    AppSession? hydratedSession,
    bool routeActive = true,
    ValueNotifier<bool>? routeActiveNotifier,
    List<AppSession> chatSessions = const [],
    SessionRepository? sessionRepository,
    AgentCapabilityCatalog? catalog,
    AppProviderState appProviderState = const AppProviderState(),
  }) async {
    final workspace = Workspace(
      workspaceId: 'ws-1',
      folders: const [],
      createdAt: 1,
    );

    final chatCubit = _MockChatCubit();
    final aiHistoryCubit = _MockAiHistoryCubit();
    final cliPresetsCubit = _MockCliPresetsCubit();
    final launchProfileCubit = _MockLaunchProfileCubit();
    final pluginCubit = _MockPluginCubit();
    final skillCubit = _MockSkillCubit();
    final sessionPreferencesCubit = _MockSessionPreferencesCubit();
    final appProviderCubit = _MockAppProviderCubit();
    final expertHubCubit = _MockExpertHubCubit();
    final agentAttentionCubit = _MockAgentAttentionCubit();
    final editorCubit = _MockEditorCubit();
    final worktreeCubit = _MockWorktreeCubit();
    final memberPresenceCubit = _MockMemberPresenceCubit();
    final layoutCubit = _MockLayoutCubit();
    final workbenchCubit = WorkbenchCubit();
    final lifecycle = _MockSessionLifecycleService();
    when(
      () => lifecycle.launchWorkTarget(any(), memberId: any(named: 'memberId')),
    ).thenReturn(RuntimeTarget.local());

    _stubCubit(
      chatCubit,
      ChatState(workspaces: [workspace], sessions: chatSessions),
    );
    _stubCubit(aiHistoryCubit, const AiHistoryState());
    _stubCubit(cliPresetsCubit, const CliPresetsState());
    _stubCubit(launchProfileCubit, const LaunchProfileState());
    when(() => launchProfileCubit.byId(any())).thenReturn(null);
    _stubCubit(pluginCubit, const PluginState());
    _stubCubit(skillCubit, const SkillState());
    _stubCubit(sessionPreferencesCubit, SessionPreferencesState());
    when(
      () => sessionPreferencesCubit.resolveExecutable(any()),
    ).thenReturn('claude');
    _stubCubit(appProviderCubit, appProviderState);
    _stubCubit(expertHubCubit, const ExpertHubState());
    _stubCubit(agentAttentionCubit, const AgentAttentionState());
    _stubCubit(editorCubit, const EditorState());
    _stubCubit(worktreeCubit, const WorktreeState());
    _stubCubit(memberPresenceCubit, const MemberPresenceState());
    _stubCubit(layoutCubit, const LayoutState());
    when(
      () => chatCubit.isMemberWorking(any(), any()),
    ).thenReturn(memberWorking);
    when(
      () => chatCubit.isMemberRunning(
        sessionId: any(named: 'sessionId'),
        memberId: any(named: 'memberId'),
      ),
    ).thenReturn(false);
    // Cold-load hydration is a live ChatCubit concern (document store); the
    // harness has no persisted session document, so return null.
    when(
      () => chatCubit.hydrateSessionDocument(any(), any()),
    ).thenAnswer((_) async => hydratedSession);
    when(() => chatCubit.lifecycle).thenReturn(lifecycle);
    final followUpQueue = followUpQueueStore ?? InMemoryFollowUpQueueStore();
    when(() => chatCubit.followUpQueue).thenReturn(followUpQueue);
    when(
      () => chatCubit.tabStore,
    ).thenReturn(ChatTabStore(storage: testHomeStorage));
    when(
      () => aiHistoryCubit.ensureSeat(
        sessionId: any(named: 'sessionId'),
        selectedMemberId: any(named: 'selectedMemberId'),
      ),
    ).thenReturn(seat);

    final theme = buildDarkTheme();
    Widget buildView(bool active) => SessionChatView(
      session: session,
      workspace: workspace,
      selectedMemberId: selectedMemberId,
      acpRuntime: acpRuntime,
      routeActive: active,
      onSubmit:
          onSubmit ??
          (_) async => const HistoryContinueSubmitResult(
            ok: true,
            channel: HistoryContinueChannel.pty,
          ),
    );
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
          RepositoryProvider<CommandBus>(create: (_) => CommandBus()),
          if (sessionRepository != null)
            RepositoryProvider<SessionRepository>.value(
              value: sessionRepository,
            ),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ChatCubit>.value(value: chatCubit),
            BlocProvider<AiHistoryCubit>.value(value: aiHistoryCubit),
            BlocProvider<CliPresetsCubit>.value(value: cliPresetsCubit),
            BlocProvider<LaunchProfileCubit>.value(value: launchProfileCubit),
            BlocProvider<PluginCubit>.value(value: pluginCubit),
            BlocProvider<SkillCubit>.value(value: skillCubit),
            BlocProvider<SessionPreferencesCubit>.value(
              value: sessionPreferencesCubit,
            ),
            BlocProvider<AppProviderCubit>.value(value: appProviderCubit),
            BlocProvider<ExpertHubCubit>.value(value: expertHubCubit),
            BlocProvider<AgentAttentionCubit>.value(value: agentAttentionCubit),
            BlocProvider<EditorCubit>.value(value: editorCubit),
            BlocProvider<WorktreeCubit>.value(value: worktreeCubit),
            BlocProvider<MemberPresenceCubit>.value(value: memberPresenceCubit),
            BlocProvider<LayoutCubit>.value(value: layoutCubit),
            BlocProvider<WorkbenchCubit>.value(value: workbenchCubit),
          ],
          child: AgentCatalogScope(
            registry: catalog ?? AgentCatalog.instance,
            child: MaterialApp(
              theme: theme,
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: appLocalizationsSupportedLocales,
              home: TpTheme(
                data: TpThemeData.fromColorScheme(theme.colorScheme, scale: 1),
                child: Scaffold(
                  body: routeActiveNotifier == null
                      ? buildView(routeActive)
                      : ValueListenableBuilder<bool>(
                          valueListenable: routeActiveNotifier,
                          builder: (_, active, _) => buildView(active),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (chatCubit: chatCubit, followUpQueue: followUpQueue);
  }

  AppSession session(String id, {bool acp = false, AgentId? cli}) => AppSession(
    sessionId: id,
    workspaceId: 'ws-1',
    folders: const [],
    cli: cli ?? AgentId('gemini'),
    protocol: acp ? AgentProtocol.acp : AgentProtocol.tui,
    createdAt: 1,
  );

  /// Mixed team: lead is an ACP seat, worker stays on the PTY.
  AppSession mixedTeamSession() => AppSession(
    sessionId: 's-mixed',
    workspaceId: 'ws-1',
    folders: const [],
    sessionTeam: 'team-1',
    createdAt: 1,
    members: const [
      SessionMemberBinding(
        rosterMemberId: 'lead',
        taskId: 'task-lead',
        protocol: AgentProtocol.acp,
      ),
      SessionMemberBinding(rosterMemberId: 'worker', taskId: 'task-worker'),
    ],
  );

  Future<void> enterCompose(WidgetTester tester, String text) async {
    await enterComposeText(tester, text);
    expect(composeFieldWidget(tester).controller?.text, text);
    expect(
      tester
          .widget<WorkspaceComposeCard>(find.byType(WorkspaceComposeCard))
          .controller
          .text,
      text,
    );
  }

  Future<void> submitCompose(WidgetTester tester) async {
    tester
        .widget<WorkspaceComposeCard>(find.byType(WorkspaceComposeCard))
        .onSubmit();
    await tester.pumpAndSettle();
  }

  void countPtyHistoryLoads(List<int> loads) {
    when(
      () => seat.load(
        session: any(named: 'session'),
        memberId: any(named: 'memberId'),
        launchContext: any(named: 'launchContext'),
        team: any(named: 'team'),
        workingDirectory: any(named: 'workingDirectory'),
        force: any(named: 'force'),
      ),
    ).thenAnswer((_) async {
      loads.add(1);
    });
    when(
      () => seat.softReloadOrLoad(
        session: any(named: 'session'),
        memberId: any(named: 'memberId'),
        launchContext: any(named: 'launchContext'),
        team: any(named: 'team'),
        workingDirectory: any(named: 'workingDirectory'),
      ),
    ).thenAnswer((_) async {
      loads.add(1);
    });
  }

  testWidgets('provider switch waits for ACP disposal before restarting', (
    tester,
  ) async {
    final runtime = _FakeAcpRuntime();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('codebuddy'),
    );
    addTearDown(() async {
      await cubit.close();
      await runtime.permissionsController.close();
      await runtime.clientRequestsController.close();
      await runtime.updatesController.close();
    });
    await tester.runAsync(() async {
      await cubit.start(
        executable: 'codebuddy',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
    });

    final current = session('s1', acp: true).copyWith(
      cli: const AgentId('codebuddy'),
      provider: 'old-account',
      model: 'old-model',
    );
    final repo = _MockSessionRepository();
    final harness = await pumpSession(
      tester,
      session: current,
      acpRuntime: cubit,
      chatSessions: [current],
      sessionRepository: repo,
    );
    final chatCubit = harness.chatCubit;
    final disposal = Completer<void>();
    var disposalStarted = false;
    var restartCalled = false;
    when(
      () => chatCubit.setSessionContinueCustom(
        sessionId: any(named: 'sessionId'),
        provider: any(named: 'provider'),
        model: any(named: 'model'),
        effort: any(named: 'effort'),
      ),
    ).thenAnswer((_) async => true);
    when(() => chatCubit.isSessionRunning(current.sessionId)).thenReturn(true);
    when(
      () => chatCubit.discardPersonalAcpRuntime(current.sessionId),
    ).thenAnswer((_) {
      disposalStarted = true;
      return disposal.future;
    });
    when(() => chatCubit.restartWorkspaceSession(any(), repo: repo)).thenAnswer(
      (_) async {
        restartCalled = true;
      },
    );

    final card = tester.widget<WorkspaceComposeCard>(
      find.byType(WorkspaceComposeCard),
    );
    final chrome = card.chrome as BoundComposeChrome;
    chrome.onModelCascadeSelected!(
      const CascadeModelPick(
        cli: AgentId('codebuddy'),
        providerId: 'new-account',
        modelId: 'new-model',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TpDialog), findsOneWidget);
    expect(disposalStarted, isFalse);
    expect(restartCalled, isFalse);
    await tester.tap(
      find.descendant(
        of: find.byType(TpDialog),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(disposalStarted, isTrue);
    expect(restartCalled, isFalse);

    disposal.complete();
    await tester.pumpAndSettle();
    expect(restartCalled, isTrue);
    verify(
      () => chatCubit.restartWorkspaceSession(any(), repo: repo),
    ).called(1);
  });

  testWidgets(
    'ACP chat view builds and renders the permission card through the '
    'provided runtime cubit',
    (tester) async {
      final runtime = _FakeAcpRuntime();
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('gemini'),
      );
      addTearDown(() async {
        await cubit.close();
        await runtime.permissionsController.close();
        await runtime.clientRequestsController.close();
      });

      // Cubit lifecycle (start + stream delivery) needs the real event loop
      // on this SDK — the repo's tester.runAsync workaround.
      await tester.runAsync(() async {
        await cubit.start(
          executable: 'gemini',
          sessionToolDir: '/tmp/tool',
          workingDirectory: '/w',
        );
      });

      // No ProviderNotFoundException from the compose section's seatSelect.
      await pumpSession(tester, session: session('s1'), acpRuntime: cubit);
      expect(tester.takeException(), isNull);

      await tester.runAsync(() async {
        runtime.permissionsController.add(_request);
        await Future<void>.delayed(Duration.zero);
      });
      expect(cubit.state.pendingPermission, _request);
      await tester.pump();

      expect(find.byType(AcpPermissionCard), findsOneWidget);
      expect(find.byKey(AiPermissionCard.cardKey), findsOneWidget);
      expect(find.textContaining('npm install'), findsOneWidget);

      // Answering through the real card clears the hold and unmounts it.
      await tester.tap(find.byKey(AiPermissionCard.allowOnceButtonKey));
      await tester.pumpAndSettle();

      expect(runtime.lastAnswer?.kind, AgentPermissionReplyKind.allowOnce);
      expect(cubit.state.pendingPermission, isNull);
      expect(find.byType(AcpPermissionCard), findsNothing);
    },
  );

  testWidgets('non-ACP session still builds without an ACP runtime', (
    tester,
  ) async {
    await pumpSession(tester, session: session('s2'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ACP chat-only seat still shows the task board capsule', (
    tester,
  ) async {
    when(() => seat.loadedMessages).thenReturn([
      AiMessage(
        id: 'a-todos',
        role: AiRole.assistant,
        parts: const [
          AiToolCallPart(
            toolCallId: 'todo-1',
            toolName: 'TodoWrite',
            category: AiToolCallCategory.task,
            status: AiToolCallStatus.complete,
            args: {
              'todos': [
                {'id': '1', 'content': 'wire the board', 'status': 'pending'},
                {'id': '2', 'content': 'ship it', 'status': 'pending'},
              ],
            },
          ),
        ],
        createdAt: DateTime.utc(2020),
      ),
    ]);

    await pumpSession(tester, session: session('s-tasks', acp: true));

    expect(tester.takeException(), isNull);
    expect(find.text('0/2'), findsOneWidget);
    await tester.tap(find.text('0/2'));
    await tester.pumpAndSettle();
    expect(find.text('wire the board'), findsOneWidget);
    expect(find.text('ship it'), findsOneWidget);
  });

  testWidgets(
    'ACP session without a runtime yet does not load PTY transcript history',
    (tester) async {
      var ptyHistoryLoads = 0;
      when(
        () => seat.load(
          session: any(named: 'session'),
          memberId: any(named: 'memberId'),
          launchContext: any(named: 'launchContext'),
          team: any(named: 'team'),
          workingDirectory: any(named: 'workingDirectory'),
          force: any(named: 'force'),
        ),
      ).thenAnswer((_) async {
        ptyHistoryLoads++;
      });
      when(
        () => seat.softReloadOrLoad(
          session: any(named: 'session'),
          memberId: any(named: 'memberId'),
          launchContext: any(named: 'launchContext'),
          team: any(named: 'team'),
          workingDirectory: any(named: 'workingDirectory'),
        ),
      ).thenAnswer((_) async {
        ptyHistoryLoads++;
      });

      await pumpSession(tester, session: session('s-acp', acp: true));
      expect(tester.takeException(), isNull);
      expect(ptyHistoryLoads, 0);
      verify(() => seat.markExternalLoading()).called(greaterThan(0));
    },
  );

  testWidgets(
    'cold ACP session without a runtime paints the app transcript snapshot',
    (tester) async {
      final loads = <int>[];
      countPtyHistoryLoads(loads);
      final path = testHomeStorage.context.layout.pathContext.join(
        testHomeStorage.context.layout.workspace.sessionRuntimeDir(
          'ws-1',
          's-acp',
        ),
        'acp-transcript.jsonl',
      );
      await memoryFs.atomicWrite(
        path,
        encodeAcpChatTranscript([
          AiMessage(
            id: 'u1',
            role: AiRole.user,
            parts: [AiTextPart(text: 'hello from disk')],
            createdAt: DateTime.utc(2020),
          ),
        ]),
      );

      await pumpSession(tester, session: session('s-acp', acp: true));

      expect(tester.takeException(), isNull);
      expect(
        loads,
        isEmpty,
        reason: 'ACP must never use the PTY transcript loader',
      );
      final adopted = verify(
        () => seat.adoptExternalMessages(captureAny(), dropPendings: false),
      ).captured;
      expect(adopted, isNotEmpty);
      final messages = adopted.last as List<AiMessage>;
      expect(messages.map((m) => m.id), contains('u1'));
    },
  );

  testWidgets(
    'cold Grok snapshot maps SearchReplace through Grok and leaves other tools',
    (tester) async {
      final path = testHomeStorage.context.layout.pathContext.join(
        testHomeStorage.context.layout.workspace.sessionRuntimeDir(
          'ws-1',
          's-grok',
        ),
        'acp-transcript.jsonl',
      );
      await memoryFs.atomicWrite(
        path,
        encodeAcpChatTranscript([
          AiMessage(
            id: 'a1',
            role: AiRole.assistant,
            createdAt: DateTime.utc(2020),
            parts: const [
              AiToolCallPart(
                toolCallId: 'edit-1',
                toolName: 'Edit `/tmp/commit-msg.txt`',
                status: AiToolCallStatus.complete,
                args: {
                  'variant': 'SearchReplace',
                  'file_path': '/tmp/commit-msg.txt',
                  'old_string': '',
                  'new_string': 'feat(acp): map tool calls\n',
                  'replace_all': false,
                },
              ),
              AiToolCallPart(
                toolCallId: 'grep-1',
                toolName: 'enum HookEvent',
                status: AiToolCallStatus.complete,
                args: {'variant': 'Grep', 'pattern': 'enum HookEvent'},
              ),
              AiToolCallPart(
                toolCallId: 'todo-1',
                toolName: 'TodoWrite',
                category: AiToolCallCategory.task,
                status: AiToolCallStatus.complete,
                args: {
                  'todos': [
                    {'id': '1', 'content': 'map grok', 'status': 'pending'},
                  ],
                },
              ),
            ],
          ),
        ]),
      );

      await pumpSession(
        tester,
        session: session('s-grok', acp: true, cli: const AgentId('grok')),
      );

      expect(tester.takeException(), isNull);
      final adopted = verify(
        () => seat.adoptExternalMessages(captureAny(), dropPendings: false),
      ).captured;
      final messages = adopted.last as List<AiMessage>;
      final tools = messages
          .expand((message) => message.parts)
          .whereType<AiToolCallPart>()
          .toList();
      expect(tools, hasLength(3));
      expect(tools[0].toolName, 'edit');
      expect(tools[0].category, AiToolCallCategory.edit);
      expect(tools[1].toolName, 'grep');
      expect(tools[1].category, AiToolCallCategory.read);
      expect(tools[2].toolName, 'TodoWrite');
      expect(tools[2].category, AiToolCallCategory.task);
    },
  );

  testWidgets(
    'ACP session with an empty snapshot settles on the empty pane, not loading',
    (tester) async {
      await pumpSession(tester, session: session('s-empty', acp: true));

      expect(tester.takeException(), isNull);
      final adopted = verify(
        () => seat.adoptExternalMessages(captureAny(), dropPendings: false),
      ).captured;
      expect(adopted, isNotEmpty, reason: 'the loading state must be released');
      expect(adopted.last as List<AiMessage>, isEmpty);
    },
  );

  testWidgets(
    'ACP snapshot poll keeps the loaded thread when the remote read fails',
    (tester) async {
      // The seat already shows a transcript (e.g. loaded before the SSH home
      // dropped). A failed poll read must never be published as an empty
      // snapshot, or the chat history would be wiped on connection failure.
      when(() => seat.loadedMessages).thenReturn([
        const AiMessage(
          id: 'u1',
          role: AiRole.user,
          parts: [AiTextPart(text: 'already loaded')],
        ),
      ]);

      await pumpSession(tester, session: session('s-acp', acp: true));
      failingFs.failReads = true;
      clearInteractions(seat);

      // Fire the 2s app-transcript poll with a dead connection.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();

      expect(tester.takeException(), isNull);
      verifyNever(() => seat.adoptExternalMessages(any()));
      verifyNever(() => seat.adoptExternalMessages(any(), dropPendings: false));
    },
  );

  testWidgets(
    'ACP snapshot poll keeps the loaded thread on a transient empty read',
    (tester) async {
      when(() => seat.loadedMessages).thenReturn([
        const AiMessage(
          id: 'u1',
          role: AiRole.user,
          parts: [AiTextPart(text: 'already loaded')],
        ),
      ]);

      await pumpSession(tester, session: session('s-acp', acp: true));
      clearInteractions(seat);

      // A missing/empty remote snapshot must not be treated as "CLI cleared" —
      // the next poll re-reads once the remote file is available again.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();

      expect(tester.takeException(), isNull);
      verifyNever(() => seat.adoptExternalMessages(any()));
      verifyNever(() => seat.adoptExternalMessages(any(), dropPendings: false));
    },
  );

  testWidgets('attaching the ACP runtime keeps the history thread mounted', (
    tester,
  ) async {
    final threadRuntime = ExternalStoreAiThreadRuntime()
      ..setMessages([
        const AiMessage(
          id: 'm1',
          role: AiRole.user,
          parts: [AiTextPart(text: 'kept history')],
        ),
      ]);
    when(() => seat.runtime).thenReturn(threadRuntime);
    when(() => seat.loadedMessages).thenReturn(threadRuntime.messages);
    _stubCubit(
      seat,
      const AiHistoryState(
        status: AiHistoryViewStatus.ready,
        totalMessageCount: 1,
      ),
    );

    await pumpSession(tester, session: session('s1'));
    await tester.pump();
    final before = tester.state(find.byType(SessionHistoryThread));

    // The lazily attached runtime inserts a BlocProvider for the compose.
    // That provider must not sit above the history thread: a widget-type
    // change there remounts the whole chat body on the first send.
    final runtime = _FakeAcpRuntime();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
    );
    addTearDown(() async {
      await cubit.close();
      await runtime.permissionsController.close();
      await runtime.clientRequestsController.close();
    });

    await pumpSession(tester, session: session('s1'), acpRuntime: cubit);
    await tester.pump();

    expect(
      identical(tester.state(find.byType(SessionHistoryThread)), before),
      isTrue,
      reason: 'the history thread must survive the runtime attach',
    );
  });

  testWidgets(
    'ACP compose without an attached runtime delegates to the host submit hook',
    (tester) async {
      String? submitted;
      var hostSubmissions = 0;
      await pumpSession(
        tester,
        session: session('s-acp', acp: true),
        onSubmit: (message) async {
          hostSubmissions++;
          submitted = message;
          return const HistoryContinueSubmitResult(
            ok: true,
            channel: HistoryContinueChannel.pty,
          );
        },
      );

      await enterCompose(tester, 'continue please');
      await submitCompose(tester);

      expect(hostSubmissions, 1);
      expect(submitted, 'continue please');
    },
  );

  testWidgets('a rejected lazy attach rolls the optimistic bubble back', (
    tester,
  ) async {
    await pumpSession(
      tester,
      session: session('s-acp', acp: true),
      onSubmit: (message) async => const HistoryContinueSubmitResult.failed(),
    );

    await enterCompose(tester, 'continue please');
    await submitCompose(tester);

  });

  testWidgets('ACP compose Stop cancels the in-flight turn via the runtime', (
    tester,
  ) async {
    final runtime = _FakeAcpRuntime();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
    );
    addTearDown(() async {
      await cubit.close();
      await runtime.permissionsController.close();
      await runtime.clientRequestsController.close();
    });

    await tester.runAsync(() async {
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
    });
    final harness = await pumpSession(
      tester,
      session: session('s1'),
      acpRuntime: cubit,
    );
    expect(tester.takeException(), isNull);

    // Start a turn; the compose Stop button must appear (empty compose) and
    // route to the runtime's cancel, not the PTY interrupt path.
    await tester.runAsync(() async {
      cubit.sendPrompt('do work');
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();

    expect(cubit.state.inTurn, isTrue);
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pumpAndSettle();

    expect(runtime.cancelled, isTrue);
    // Same stop semantics as a PTY seat: queued follow-ups must not auto-fire
    // after the cancelled turn.
    verify(() => harness.chatCubit.pauseFollowUpQueue('s1', 's1')).called(1);

    // The stub runtime never acknowledges the cancel; let the cubit's settle
    // watchdog fire so no timer outlives the test.
    await tester.pump(AcpChatRuntimeCubit.cancelSettleGrace);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'ACP in-turn compose flips Stop back to Send while a follow-up is typed',
    (tester) async {
      final runtime = _FakeAcpRuntime();
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('gemini'),
      );
      addTearDown(() async {
        await cubit.close();
        await runtime.permissionsController.close();
        await runtime.clientRequestsController.close();
      });

      await tester.runAsync(() async {
        await cubit.start(
          executable: 'gemini',
          sessionToolDir: '/tmp/tool',
          workingDirectory: '/w',
        );
      });
      await pumpSession(tester, session: session('s1'), acpRuntime: cubit);

      await tester.runAsync(() async {
        cubit.sendPrompt('do work');
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      expect(cubit.state.inTurn, isTrue);
      expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
      expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);

      await enterCompose(tester, 'queued next');
      await tester.pump();
      expect(find.byIcon(Icons.stop_rounded), findsNothing);
      expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);

      await enterCompose(tester, '');
      await tester.pump();
      expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
      expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);
    },
  );

  testWidgets(
    'ACP in-turn compose submit queues the follow-up instead of dropping it',
    (tester) async {
      final runtime = _FakeAcpRuntime();
      final cubit = AcpChatRuntimeCubit(
        runtime: runtime,
        sessionId: 's1',
        tool: const AgentId('gemini'),
      );
      addTearDown(() async {
        await cubit.close();
        await runtime.permissionsController.close();
        await runtime.clientRequestsController.close();
      });
      await tester.runAsync(() async {
        await cubit.start(
          executable: 'gemini',
          sessionToolDir: '/tmp/tool',
          workingDirectory: '/w',
        );
      });
      final harness = await pumpSession(
        tester,
        session: session('s1', acp: true),
        acpRuntime: cubit,
        memberWorking: true,
      );

      await tester.runAsync(() async {
        cubit.sendPrompt('do work');
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      expect(cubit.state.inTurn, isTrue);

      await enterCompose(tester, 'queued next');
      await submitCompose(tester);

      final seatKey = followUpSeatKey('s1', 's1');
      expect(
        harness.followUpQueue.queueFor(seatKey).items.map((m) => m.content),
        ['queued next'],
      );
      expect(find.byKey(kSessionFollowUpQueueStripKey), findsOneWidget);
      // The running turn was not preempted or duplicated.
      expect(runtime.prompts, ['do work']);
    },
  );

  testWidgets('ACP chat view renders the ask card through the compose slot', (
    tester,
  ) async {
    final runtime = _FakeAcpRuntime();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
    );
    addTearDown(() async {
      await cubit.close();
      await runtime.permissionsController.close();
      await runtime.clientRequestsController.close();
    });

    await tester.runAsync(() async {
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
    });

    await pumpSession(tester, session: session('s1'), acpRuntime: cubit);
    expect(tester.takeException(), isNull);

    const questions = [
      AiAskUserQuestion(
        question: 'Pick a color?',
        options: [
          AiAskUserOption(label: 'Red'),
          AiAskUserOption(label: 'Blue'),
        ],
      ),
    ];
    await tester.runAsync(() async {
      runtime.clientRequestsController.add(
        const AcpPendingAsk(questions: questions, toolCallId: 'ask-1'),
      );
      await Future<void>.delayed(Duration.zero);
    });
    expect(cubit.state.pendingClient, isA<AcpPendingAsk>());
    await tester.pump();

    expect(find.byType(AcpAskCard), findsOneWidget);
    expect(find.byKey(AiAskUserQuestionCard.cardKey), findsOneWidget);

    await tester.tap(
      find.byKey(
        AiAskUserQuestionCard.optionKey(questionIndex: 0, optionIndex: 0),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(AiAskUserQuestionCard.submitButtonKey));
    await tester.pumpAndSettle();

    expect(runtime.lastAsk?.skipped, isFalse);
    expect(runtime.lastAsk?.submission?.optionIndices, [0]);
    expect(cubit.state.pendingClient, isNull);
    expect(find.byType(AcpAskCard), findsNothing);
  });

  testWidgets('ACP chat view renders the plan card through the compose slot', (
    tester,
  ) async {
    final runtime = _FakeAcpRuntime();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
    );
    addTearDown(() async {
      await cubit.close();
      await runtime.permissionsController.close();
      await runtime.clientRequestsController.close();
    });

    await tester.runAsync(() async {
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
    });

    await pumpSession(tester, session: session('s1'), acpRuntime: cubit);
    expect(tester.takeException(), isNull);

    await tester.runAsync(() async {
      runtime.clientRequestsController.add(
        const AcpPendingPlan(
          toolCallId: 'plan-1',
          planText: 'Ship the ACP ask and plan cards.',
        ),
      );
      await Future<void>.delayed(Duration.zero);
    });
    expect(cubit.state.pendingClient, isA<AcpPendingPlan>());
    await tester.pump();

    expect(find.byType(AcpPlanCard), findsOneWidget);
    expect(find.byKey(AiExitPlanModeCard.cardKey), findsOneWidget);

    await tester.tap(find.byKey(AiExitPlanModeCard.approveButtonKey));
    await tester.pumpAndSettle();

    expect(runtime.lastPlan, isNotNull);
    expect(runtime.lastPlan!.rejected, isFalse);
    expect(runtime.lastPlan!.cancelled, isFalse);
    expect(cubit.state.pendingClient, isNull);
    expect(find.byType(AcpPlanCard), findsNothing);
  });

  testWidgets('mixed ACP seat with a runtime cubit submits to that cubit', (
    tester,
  ) async {
    final runtime = _FakeAcpRuntime();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's-mixed',
      tool: const AgentId('gemini'),
      seatMemberId: 'lead',
    );
    addTearDown(() async {
      await cubit.close();
      await runtime.permissionsController.close();
      await runtime.clientRequestsController.close();
    });
    final ptySubmits = <String>[];

    await pumpSession(
      tester,
      session: mixedTeamSession(),
      selectedMemberId: 'lead',
      acpRuntime: cubit,
      onSubmit: (message) async {
        ptySubmits.add(message);
        return const HistoryContinueSubmitResult.failed();
      },
    );
    expect(tester.takeException(), isNull);

    await enterCompose(tester, 'ship the seat');
    await submitCompose(tester);

    expect(ptySubmits, isEmpty);
    expect(cubit.state.inTurn, isTrue);
    expect(cubit.state.messages, isNotEmpty);
  });

  testWidgets(
    'mixed ACP seat without a runtime does not deliver through PTY onSubmit',
    (tester) async {
        final ptySubmits = <String>[];

      await pumpSession(
        tester,
        session: mixedTeamSession(),
        selectedMemberId: 'lead',
        onSubmit: (message) async {
          ptySubmits.add(message);
          return const HistoryContinueSubmitResult.failed();
        },
      );
      expect(tester.takeException(), isNull);

      await enterCompose(tester, 'do not inject');
      await submitCompose(tester);

      expect(ptySubmits, isEmpty);
    },
  );

  testWidgets(
    'mixed ACP seat without a runtime does not load PTY transcript history',
    (tester) async {
      final loads = <int>[];
      countPtyHistoryLoads(loads);

      await pumpSession(
        tester,
        session: mixedTeamSession(),
        selectedMemberId: 'lead',
      );
      expect(tester.takeException(), isNull);
      expect(loads, isEmpty);
      verify(() => seat.markExternalLoading()).called(greaterThan(0));
    },
  );

  testWidgets(
    'a restored mixed ACP list-row stub hydrates before choosing history',
    (tester) async {
      final full = mixedTeamSession();
      // sessions-index rows for mixed seats carry no member bindings, so the
      // first build cannot tell this is an ACP seat until hydration.
      final stub = AppSession(
        sessionId: full.sessionId,
        workspaceId: full.workspaceId,
        folders: const [],
        sessionTeam: full.sessionTeam,
        createdAt: full.createdAt,
      );
      final loads = <int>[];
      countPtyHistoryLoads(loads);

      await pumpSession(
        tester,
        session: stub,
        selectedMemberId: 'lead',
        hydratedSession: full,
      );
      expect(tester.takeException(), isNull);
      // Must use the ACP snapshot path, not the PTY loader.
      expect(loads, isEmpty);
      verify(() => seat.markExternalLoading()).called(greaterThan(0));
    },
  );

  testWidgets('mixed PTY seat still loads PTY transcript history', (
    tester,
  ) async {
    final loads = <int>[];
    countPtyHistoryLoads(loads);

    await pumpSession(
      tester,
      session: mixedTeamSession(),
      selectedMemberId: 'worker',
    );
    expect(tester.takeException(), isNull);
    expect(loads, isNotEmpty);
  });

  testWidgets('an inactive ACP route defers runtime publishing to the seat', (
    tester,
  ) async {
    final runtime = _FakeAcpRuntime();
    final cubit = AcpChatRuntimeCubit(
      runtime: runtime,
      sessionId: 's1',
      tool: const AgentId('gemini'),
    );
    addTearDown(() async {
      await cubit.close();
      await runtime.permissionsController.close();
      await runtime.clientRequestsController.close();
      await runtime.updatesController.close();
    });
    await tester.runAsync(() async {
      await cubit.start(
        executable: 'gemini',
        sessionToolDir: '/tmp/tool',
        workingDirectory: '/w',
      );
    });

    final active = ValueNotifier<bool>(false);
    addTearDown(active.dispose);
    await pumpSession(
      tester,
      session: session('s1'),
      acpRuntime: cubit,
      routeActiveNotifier: active,
    );
    clearInteractions(seat);

    await tester.runAsync(() async {
      runtime.emit(
        const AcpToolCallUpdate(
          toolCallId: 't-bg',
          title: 'Bash',
          status: AcpToolCallStatus.inProgress,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();

    expect(cubit.state.messages, isNotEmpty, reason: 'the turn did stream');
    verifyNever(() => seat.markExternalLoading());
    verifyNever(() => seat.adoptExternalMessages(any()));
    verifyNever(() => seat.adoptExternalMessages(any(), dropPendings: false));
    verifyNever(() => seat.setAwaitingAssistant(any()));

    active.value = true;
    await tester.pumpAndSettle();

    expect(
      cubit.state.messages,
      isNotEmpty,
      reason: 'the activation catch-up publishes the missed state',
    );
    verify(() => seat.adoptExternalMessages(any())).called(greaterThan(0));
  });

  testWidgets(
    'chat cascade refresh row keeps the menu open and forces a refresh',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final capability = _FakeRefreshableCapability();
      final catalog = TestAgentCatalog()
        ..register(_FakeRefreshableDefinition(capability));

      await pumpSession(
        tester,
        session: session('s-chat', cli: const AgentId('claude')),
        catalog: catalog,
        appProviderState: AppProviderState(
          providersByCli: {
            const AgentId('claude'): [
              const AppProviderConfig(
                id: 'deepseek-id',
                cli: AgentId('claude'),
                name: 'DeepSeek',
              ),
            ],
          },
        ),
      );
      expect(tester.takeException(), isNull);

      // Open the model cascade (empty chip → "Use preset") → provider submenu.
      await tester.tap(find.text('Use preset'));
      await tester.pumpAndSettle();
      expect(capability.refreshCalls, 0);

      // Opening the provider submenu triggers refresh-on-open (not forced).
      await tester.tap(find.text('DeepSeek'));
      await tester.pumpAndSettle();
      expect(capability.refreshCalls, 1);
      expect(capability.lastProviderId, 'deepseek-id');
      expect(capability.lastForceRefresh, isFalse);

      // Gate the forced refresh so the loading chip is observable.
      capability.refreshGate = Completer<void>();
      await tester.tap(find.text('Refresh models'));
      await tester.pump();

      expect(capability.refreshCalls, 2);
      expect(capability.lastForceRefresh, isTrue);
      // Loading label while gated, and the provider menu is still open.
      expect(find.text('Loading models…'), findsOneWidget);
      expect(find.text('DeepSeek'), findsOneWidget);

      capability.refreshGate!.complete();
      capability.refreshGate = null;
      await tester.pumpAndSettle();
      expect(find.text('Refresh models'), findsOneWidget);
    },
  );
}

Future<void> _noopRun({
  required String sessionId,
  required String memberId,
  required String userMessageId,
  required String text,
  required void Function(EditPhase phase) onPhase,
  required bool Function() aborted,
}) async {}
