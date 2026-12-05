import 'package:teampilot_common/agent_id.dart';
import 'package:ai_message_core/ai_message_core.dart'
    show AiMessage, AiRole, AiTextPart, ExternalStoreAiThreadRuntime;
import 'dart:async';
import 'package:extended_text_field/extended_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/ai_history_cubit.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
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
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot/pages/chat/history_continue_delivery.dart';
import 'package:teampilot/pages/chat/session_chat_view.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/commands/command_bus.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft_cache.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft_store.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_token_document.dart';
import 'package:teampilot/services/chat/conversation/follow_up/follow_up_queue.dart';
import 'package:teampilot/services/chat/conversation/history/history_awaiting_working_sync.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/theme/app_theme.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import '../../support/compose_field_test_utils.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import '../../support/send_stub_mixin.dart';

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
  Future<AppSession?> hydrateSessionDocument(
    String workspaceId,
    String sessionId,
  ) async => null;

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

class _MockAppProviderCubit extends Mock implements AppProviderCubit {}

class _MockExpertHubCubit extends Mock implements ExpertHubCubit {}

class _MockAgentAttentionCubit extends Mock implements AgentAttentionCubit {}

class _MockEditorCubit extends Mock implements EditorCubit {}

class _MockWorktreeCubit extends Mock implements WorktreeCubit {}

class _MockMemberPresenceCubit extends Mock implements MemberPresenceCubit {}

class _MockLayoutCubit extends Mock implements LayoutCubit {}

class _MockSessionLifecycleService extends Mock
    implements SessionLifecycleService {}

void _stubCubit<TState>(Cubit<TState> cubit, TState state) {
  when(() => cubit.state).thenReturn(state);
  when(() => cubit.stream).thenAnswer((_) => Stream<TState>.empty());
}

void main() {
  late _MockAiHistorySeat seat;
  late ExternalStoreAiThreadRuntime runtime;

  setUpAll(() {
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
  });

  setUp(() {
    setUpTestAppStorage();
    installTestHomeStorage(
      filesystem: InMemoryFilesystem(),
      paths: const AppPaths('/compose-draft-test'),
      home: '/compose-draft-test',
      cwd: '/compose-draft-test',
    );
    composeDraftCache.clear();

    seat = _MockAiHistorySeat();
    runtime = ExternalStoreAiThreadRuntime();
    _stubCubit(seat, const AiHistoryState());
    when(() => seat.subagentAttachments).thenReturn(const {});
    when(() => seat.runtime).thenReturn(runtime);
    when(() => seat.loadedMessages).thenReturn(const []);
    when(() => seat.removePendingById(any())).thenAnswer((_) async {});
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

  Future<void> pumpSession(
    WidgetTester tester, {
    required AppSession session,
    Future<HistoryContinueSubmitResult> Function(String)? onSubmit,
  }) async {
    final workspace = Workspace(
      workspaceId: 'ws-1',
      folders: const [WorkspaceFolder(path: '/work')],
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

    _stubCubit(chatCubit, ChatState(workspaces: [workspace]));
    _stubCubit(aiHistoryCubit, const AiHistoryState());
    _stubCubit(cliPresetsCubit, const CliPresetsState());
    _stubCubit(launchProfileCubit, const LaunchProfileState());
    _stubCubit(pluginCubit, const PluginState());
    _stubCubit(skillCubit, const SkillState());
    _stubCubit(sessionPreferencesCubit, SessionPreferencesState());
    _stubCubit(appProviderCubit, const AppProviderState());
    _stubCubit(expertHubCubit, const ExpertHubState());
    _stubCubit(agentAttentionCubit, const AgentAttentionState());
    _stubCubit(editorCubit, const EditorState());
    _stubCubit(worktreeCubit, const WorktreeState());
    _stubCubit(memberPresenceCubit, const MemberPresenceState());
    _stubCubit(layoutCubit, const LayoutState());
    when(() => chatCubit.isMemberWorking(any(), any())).thenReturn(false);
    when(
      () => chatCubit.isMemberRunning(
        sessionId: any(named: 'sessionId'),
        memberId: any(named: 'memberId'),
      ),
    ).thenReturn(false);
    when(() => chatCubit.lifecycle).thenReturn(lifecycle);
    when(
      () => chatCubit.followUpQueue,
    ).thenReturn(InMemoryFollowUpQueueStore());
    when(
      () => chatCubit.tabStore,
    ).thenReturn(ChatTabStore(storage: testHomeStorage));
    when(
      () => aiHistoryCubit.ensureSeat(
        sessionId: any(named: 'sessionId'),
        selectedMemberId: any(named: 'selectedMemberId'),
      ),
    ).thenReturn(seat);
    when(() => worktreeCubit.worktreesForProject(any())).thenReturn(const []);

    final theme = buildDarkTheme();
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<CommandBus>(create: (_) => CommandBus()),
          RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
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
            registry: AgentCatalog.instance,
            child: MaterialApp(
              theme: theme,
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: appLocalizationsSupportedLocales,
              home: TpTheme(
                data: TpThemeData.fromColorScheme(theme.colorScheme, scale: 1),
                child: Scaffold(
                  body: SessionChatView(
                    session: session,
                    workspace: workspace,
                    selectedMemberId: '',
                    onSubmit:
                        onSubmit ??
                        (_) async => const HistoryContinueSubmitResult(
                          ok: true,
                          channel: HistoryContinueChannel.pty,
                        ),
                    routeActive: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('restores the cached session draft on mount', (tester) async {
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'ws-1',
      folders: const [WorkspaceFolder(path: '/work')],
      cli: AgentId('claude'),
      createdAt: 1,
    );
    composeDraftCache.setSessionDraft(
      's1',
      ComposeDraft(text: 'continue this'),
    );

    await pumpSession(tester, session: session);

    final field = composeFieldWidget(tester);
    expect(field.controller!.text, 'continue this');
  });

  testWidgets('restores token chips with the cached session draft', (
    tester,
  ) async {
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'ws-1',
      folders: const [WorkspaceFolder(path: '/work')],
      cli: AgentId('claude'),
      createdAt: 1,
    );
    composeDraftCache.setSessionDraft(
      's1',
      const ComposeDraft(
        text: '@a hi',
        tokens: [
          ComposeToken(
            id: 't',
            kind: ComposeTokenKind.fileReference,
            start: 0,
            end: 2,
            payload: '@a',
          ),
        ],
      ),
    );

    await pumpSession(tester, session: session);

    expect(find.text('@a'), findsOneWidget);
  });

  testWidgets('session restores persisted draft after cache reset', (
    tester,
  ) async {
    await tester.runAsync(
      () => ComposeDraftStore(
        fs: testHomeStorage.fs,
        rootPath: testHomeStorage.appDataRoot,
      ).saveSession('ws-1', 's1', ComposeDraft(text: 'retry after restart')),
    );
    composeDraftCache.clear();

    await pumpSession(
      tester,
      session: AppSession(
        sessionId: 's1',
        workspaceId: 'ws-1',
        folders: const [WorkspaceFolder(path: '/work')],
        cli: AgentId('claude'),
        createdAt: 1,
      ),
    );
    await _flushRealIo(tester);

    expect(_composeField(tester).controller!.text, 'retry after restart');
  });

  testWidgets('typing writes the draft into the cache', (tester) async {
    final session = AppSession(
      sessionId: 's2',
      workspaceId: 'ws-1',
      folders: const [WorkspaceFolder(path: '/work')],
      cli: AgentId('claude'),
      createdAt: 1,
    );

    await pumpSession(tester, session: session);
    await enterComposeText(tester, 'draft two');
    await tester.pump();

    expect(composeDraftCache.sessionDraft('s2')?.text, 'draft two');
  });

  testWidgets('remounting after unmount restores the typed draft', (
    tester,
  ) async {
    final session = AppSession(
      sessionId: 's3',
      workspaceId: 'ws-1',
      folders: const [WorkspaceFolder(path: '/work')],
      cli: AgentId('claude'),
      createdAt: 1,
    );

    await pumpSession(tester, session: session);
    await enterComposeText(tester, 'keep me');
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpSession(tester, session: session);
    await tester.pumpAndSettle();

    final field = composeFieldWidget(tester);
    expect(field.controller!.text, 'keep me');
  });

  testWidgets('failed session delivery clears the persisted draft', (
    tester,
  ) async {
    final session = _session('s4');
    await pumpSession(
      tester,
      session: session,
      onSubmit: (_) async => const HistoryContinueSubmitResult.failed(),
    );

    await enterComposeText(tester, 'do not lose this');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();

    expect(_composeField(tester).controller!.text, isEmpty);
    expect(
      await ComposeDraftStore(
        fs: testHomeStorage.fs,
        rootPath: testHomeStorage.appDataRoot,
      ).loadSession('ws-1', 's4'),
      isNull,
    );
  });

  testWidgets(
    'submit discards the draft immediately so remount cannot refill compose',
    (tester) async {
      final session = _session('s-midflight');
      final release = Completer<HistoryContinueSubmitResult>();
      var sawDraftDuringSubmit = true;

      await pumpSession(
        tester,
        session: session,
        onSubmit: (_) async {
          sawDraftDuringSubmit =
              composeDraftCache.sessionDraft(session.sessionId) != null ||
              (await ComposeDraftStore(
                    fs: testHomeStorage.fs,
                    rootPath: testHomeStorage.appDataRoot,
                  ).loadSession('ws-1', session.sessionId)) !=
                  null;
          return release.future;
        },
      );

      await enterComposeText(tester, 'in flight');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();

      // Mid-delivery remount must not resurrect the typed text.
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpSession(
        tester,
        session: session,
        onSubmit: (_) async => const HistoryContinueSubmitResult(
          ok: true,
          channel: HistoryContinueChannel.pty,
        ),
      );
      await _flushRealIo(tester);

      expect(_composeField(tester).controller!.text, isEmpty);
      expect(composeDraftCache.sessionDraft(session.sessionId), isNull);
      expect(sawDraftDuringSubmit, isFalse);

      release.complete(
        const HistoryContinueSubmitResult(
          ok: true,
          channel: HistoryContinueChannel.pty,
        ),
      );
      await tester.pumpAndSettle();
    },
  );

  testWidgets('successful session delivery removes the persisted draft', (
    tester,
  ) async {
    final session = _session('s5');
    await pumpSession(
      tester,
      session: session,
      onSubmit: (_) async => const HistoryContinueSubmitResult(
        ok: true,
        channel: HistoryContinueChannel.pty,
      ),
    );

    await enterComposeText(tester, 'delivered');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();

    expect(
      await ComposeDraftStore(
        fs: testHomeStorage.fs,
        rootPath: testHomeStorage.appDataRoot,
      ).loadSession('ws-1', 's5'),
      isNull,
    );
  });

  testWidgets('a failed persisted-draft clear still delivers the message', (
    tester,
  ) async {
    installTestHomeStorage(
      filesystem: _FailingDraftClearFilesystem(),
      paths: const AppPaths('/compose-draft-test'),
      home: '/compose-draft-test',
      cwd: '/compose-draft-test',
    );
    final session = _session('s-clear-fails');
    var submitted = 0;
    await pumpSession(
      tester,
      session: session,
      onSubmit: (_) async {
        submitted++;
        return const HistoryContinueSubmitResult(
          ok: true,
          channel: HistoryContinueChannel.pty,
        );
      },
    );

    await enterComposeText(tester, 'send even if cleanup fails');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();

    expect(submitted, 1);
    expect(_composeField(tester).controller!.text, isEmpty);
    expect(composeDraftCache.sessionDraft(session.sessionId), isNull);
  });

}

AppSession _session(String sessionId) => AppSession(
  sessionId: sessionId,
  workspaceId: 'ws-1',
  folders: const [WorkspaceFolder(path: '/work')],
  cli: AgentId('claude'),
  createdAt: 1,
);

/// Fails only the empty-document write that a draft clear produces, so typing
/// still persists and the submit-time persistent clear throws.
class _FailingDraftClearFilesystem extends InMemoryFilesystem {
  @override
  Future<void> atomicWrite(String path, String content) {
    if (path.endsWith('compose-drafts.json') &&
        content.contains('"sessions":{}')) {
      throw StateError('draft clear failed');
    }
    return super.atomicWrite(path, content);
  }
}

ExtendedTextField _composeField(WidgetTester tester) =>
    composeFieldWidget(tester);

Future<void> _flushRealIo(WidgetTester tester, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
  }
}

Future<void> _noopRun({
  required String sessionId,
  required String memberId,
  required String userMessageId,
  required String text,
  required void Function(EditPhase phase) onPhase,
  required bool Function() aborted,
}) async {}
