import 'dart:async';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_ui/shared_ui.dart';

import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/ai_history_cubit.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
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
import 'package:teampilot/models/failed_message_record.dart';
import 'package:teampilot/models/runtime_target.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot/pages/chat/chat_find_bar.dart';
import 'package:teampilot/pages/chat/history_continue_delivery.dart';
import 'package:teampilot/pages/chat/operator_history_send.dart'
    show OperatorMailboxQueuedEvent;
import 'package:teampilot/pages/chat/session_chat_view.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft_cache.dart';
import 'package:teampilot/services/chat/conversation/follow_up/follow_up_queue.dart';
import 'package:teampilot/services/chat/conversation/history/chat_transcript_find_controller.dart';
import 'package:teampilot/services/chat/conversation/history/failed_message_store.dart';
import 'package:teampilot/services/chat/conversation/history/history_awaiting_working_sync.dart';
import 'package:teampilot/services/chat/rewind/edit/edit_operation.dart';
import 'package:teampilot/services/chat/rewind/edit/seat_edit_coordinator.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry_scope.dart';
import 'package:teampilot/services/commands/command_bus.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/theme/app_theme.dart';
import 'package:teampilot/widgets/find/find_bar_widgets.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';

void main() {
  testWidgets('ChatFindBar shows counter and navigates through hits', (
    tester,
  ) async {
    final messages = <AiMessage>[
      for (var i = 0; i < 4; i++)
        AiMessage(
          id: 'm-$i',
          role: i.isEven ? AiRole.user : AiRole.assistant,
          parts: [
            AiTextPart(text: i == 3 ? 'fix the alpha bug' : 'alpha note $i'),
          ],
        ),
    ];
    final controller = ChatTranscriptFindController(
      messagesProvider: () => messages,
    );
    addTearDown(controller.dispose);
    final query = TextEditingController();
    final focus = FocusNode();
    addTearDown(query.dispose);
    addTearDown(focus.dispose);
    final navigated = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: ChatFindBar(
            controller: controller,
            queryController: query,
            focusNode: focus,
            onNavigate: (hit) => navigated.add(hit.messageId),
            onClose: () {},
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'alpha');
    // Fire the 120ms debounce and rebuild from the notifyListeners.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(controller.hits.length, 4);
    expect(find.text('1/4'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.pumpAndSettle();
    expect(controller.currentIndex, 1);
    expect(find.text('2/4'), findsOneWidget);
    expect(navigated.last, 'm-1');
  });

  testWidgets('ChatFindBar zero-match query shows the no-results label', (
    tester,
  ) async {
    final messages = <AiMessage>[
      AiMessage(
        id: 'm-0',
        role: AiRole.user,
        parts: const [AiTextPart(text: 'alpha note')],
      ),
    ];
    final controller = ChatTranscriptFindController(
      messagesProvider: () => messages,
    );
    addTearDown(controller.dispose);
    final query = TextEditingController();
    final focus = FocusNode();
    addTearDown(query.dispose);
    addTearDown(focus.dispose);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: ChatFindBar(
            controller: controller,
            queryController: query,
            focusNode: focus,
            onNavigate: (_) {},
            onClose: () {},
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'zzz-none');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(controller.hasQuery, isTrue);
    expect(controller.hits, isEmpty);
    expect(find.text('No matches'), findsOneWidget);
    expect(find.text('Loading conversation…'), findsNothing);
  });

  testWidgets('ChatFindBar tapping a result row syncs the n/N counter', (
    tester,
  ) async {
    // Space the matches well beyond the snippet window (lead 48 / trail 96) so
    // each row's snippet is unique, letting the tap target a single row.
    final messages = <AiMessage>[
      AiMessage(
        id: 'm-0',
        role: AiRole.user,
        parts: [AiTextPart(text: '${'0' * 200} alpha zero')],
      ),
      AiMessage(
        id: 'm-1',
        role: AiRole.assistant,
        parts: [AiTextPart(text: '${'1' * 200} alpha one')],
      ),
      AiMessage(
        id: 'm-2',
        role: AiRole.user,
        parts: [AiTextPart(text: '${'2' * 200} alpha two')],
      ),
    ];
    final controller = ChatTranscriptFindController(
      messagesProvider: () => messages,
    );
    addTearDown(controller.dispose);
    final query = TextEditingController();
    final focus = FocusNode();
    addTearDown(query.dispose);
    addTearDown(focus.dispose);
    final navigated = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: ChatFindBar(
            controller: controller,
            queryController: query,
            focusNode: focus,
            onNavigate: (hit) => navigated.add(hit.messageId),
            onClose: () {},
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'alpha');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(controller.hits.length, 3);
    expect(find.text('1/3'), findsOneWidget);

    await tester.tap(find.textContaining('alpha one'));
    await tester.pump();

    expect(controller.currentIndex, 1);
    expect(find.text('2/3'), findsOneWidget);
    expect(navigated.last, 'm-1');
  });

  testWidgets('ChatFindBar Escape closes the find bar', (tester) async {
    final controller = ChatTranscriptFindController(
      messagesProvider: () => const [],
    );
    addTearDown(controller.dispose);
    final query = TextEditingController();
    final focus = FocusNode();
    addTearDown(query.dispose);
    addTearDown(focus.dispose);
    var closed = false;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: ChatFindBar(
            controller: controller,
            queryController: query,
            focusNode: focus,
            onNavigate: (_) {},
            onClose: () => closed = true,
          ),
        ),
      ),
    );

    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(closed, isTrue);
  });

  testWidgets('ChatFindBar is a pill until results expand it', (tester) async {
    final messages = <AiMessage>[
      AiMessage(
        id: 'm-0',
        role: AiRole.user,
        parts: const [AiTextPart(text: 'alpha note')],
      ),
    ];
    final controller = ChatTranscriptFindController(
      messagesProvider: () => messages,
    );
    addTearDown(controller.dispose);
    final query = TextEditingController();
    final focus = FocusNode();
    addTearDown(query.dispose);
    addTearDown(focus.dispose);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: ChatFindBar(
            controller: controller,
            queryController: query,
            focusNode: focus,
            onNavigate: (_) {},
            onClose: () {},
          ),
        ),
      ),
    );

    FindBarPanel panel() =>
        tester.widget<FindBarPanel>(find.byType(FindBarPanel));

    expect(panel().borderRadius, FindBarPanel.kPillRadius);

    await tester.enterText(find.byType(TextField), 'alpha');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(controller.hits, isNotEmpty);
    expect(panel().borderRadius, FindBarPanel.kCardRadius);
  });

  group('SessionChatView transcript menu actions', () {
    late _MockAiHistorySeat seat;
    late ExternalStoreAiThreadRuntime runtime;

    setUpAll(() {
      registerFallbackValue(_FakeFailedMessageStore());
      registerFallbackValue(
        FailedMessageRecord(
          id: 'fallback',
          text: '',
          createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        ),
      );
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
      registerFallbackValue(<AiMessage>[]);
    });

    setUp(() {
      setUpTestAppStorage();
      installTestHomeStorage(
        filesystem: InMemoryFilesystem(),
        paths: const AppPaths('/chat-find-view-test'),
        home: '/chat-find-view-test',
        cwd: '/chat-find-view-test',
      );
      composeDraftCache.clear();

      seat = _MockAiHistorySeat();
      runtime = ExternalStoreAiThreadRuntime();
      _stubCubit(seat, const AiHistoryState());
      when(() => seat.isClosed).thenReturn(false);
      when(() => seat.subagentAttachments).thenReturn(const {});
      when(() => seat.runtime).thenReturn(runtime);
      when(() => seat.loadedMessages).thenReturn(const []);
      when(() => seat.pendingDeliveryStatuses).thenReturn(const {});
      when(
        () => seat.hydratePendingUsers(
          store: any(named: 'store'),
          workspaceId: any(named: 'workspaceId'),
          sessionId: any(named: 'sessionId'),
        ),
      ).thenAnswer((_) async {});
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
        () =>
            lifecycle.launchWorkTarget(any(), memberId: any(named: 'memberId')),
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
        () => chatCubit.operatorMailboxQueued,
      ).thenAnswer((_) => const Stream<OperatorMailboxQueuedEvent>.empty());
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
              BlocProvider<AgentAttentionCubit>.value(
                value: agentAttentionCubit,
              ),
              BlocProvider<EditorCubit>.value(value: editorCubit),
              BlocProvider<WorktreeCubit>.value(value: worktreeCubit),
              BlocProvider<MemberPresenceCubit>.value(
                value: memberPresenceCubit,
              ),
              BlocProvider<LayoutCubit>.value(value: layoutCubit),
              BlocProvider<WorkbenchCubit>.value(value: workbenchCubit),
            ],
            child: CliToolRegistryScope(
              registry: CliToolRegistry.builtIn(),
              child: MaterialApp(
                theme: theme,
                localizationsDelegates: appLocalizationsDelegates,
                supportedLocales: appLocalizationsSupportedLocales,
                // Pin English so the context-menu label is the literal
                // "Find in chat" the assertions look for (host locale is zh).
                locale: const Locale('en'),
                home: TpTheme(
                  data: TpThemeData.fromColorScheme(
                    theme.colorScheme,
                    scale: 1,
                  ),
                  child: Scaffold(
                    body: SessionChatView(
                      session: session,
                      workspace: workspace,
                      selectedMemberId: '',
                      onSubmit: (_) async => const HistoryContinueSubmitResult(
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

    testWidgets(
      'right-click Find in chat opens the bar and a repeat keeps it open',
      (tester) async {
        runtime.setMessages([
          for (var i = 0; i < 5; i++)
            AiMessage(
              id: 'm$i',
              role: AiRole.user,
              parts: [AiTextPart(text: 'msg $i')],
            ),
        ]);

        await pumpSession(tester, session: _session('s-find'));

        // The thread is mounted and its transcript text is on screen.
        expect(find.text('msg 0'), findsOneWidget);
        expect(find.byType(ChatFindBar), findsNothing);

        // Open the bar through the real right-click menu path (_openFind).
        // Use the newest message: the thread anchors to the bottom, so older
        // turns sit above the scroll viewport and are not hit-testable.
        await _openTranscriptMenu(tester, 'msg 4');
        expect(isTpActionMenuOpen, isTrue);
        expect(find.text('Find in chat'), findsOneWidget);
        await tester.tap(find.text('Find in chat'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byType(ChatFindBar), findsOneWidget);

        // Repeat the action while the bar is already visible: _openFind must
        // focus the existing bar, not toggle it closed.
        await _openTranscriptMenu(tester, 'msg 4');
        expect(find.text('Find in chat'), findsOneWidget);
        await tester.tap(find.text('Find in chat'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byType(ChatFindBar), findsOneWidget);
      },
    );

    testWidgets('right-click Jump to user message opens the dialog', (
      tester,
    ) async {
      final messages = <AiMessage>[
        for (var i = 0; i < 3; i++)
          AiMessage(
            id: 'm$i',
            role: AiRole.user,
            parts: [AiTextPart(text: 'jump $i')],
          ),
      ];
      runtime.setMessages(messages);
      when(() => seat.loadedMessages).thenReturn(messages);

      await pumpSession(tester, session: _session('s-jump'));

      expect(find.text('jump 0'), findsOneWidget);

      // Use the newest message: the thread anchors to the bottom, so older
      // turns may sit above the viewport and not be hit-testable.
      await _openTranscriptMenu(tester, 'jump 2');
      expect(isTpActionMenuOpen, isTrue);
      expect(find.text('Jump to user message'), findsOneWidget);

      await tester.tap(find.text('Jump to user message'));
      await tester.pumpAndSettle();

      expect(find.text('User messages'), findsOneWidget);
      expect(find.text('Filter user messages'), findsOneWidget);
      // Scope to the dialog: the transcript behind it also renders 'jump 1',
      // so a bare text finder would pass even if the list were empty.
      expect(
        find.descendant(
          of: find.byType(TpDialog),
          matching: find.text('jump 1'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('pending-only runtime does not offer the jump item', (
      tester,
    ) async {
      runtime.setMessages([
        AiMessage(
          id: 'p0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'pending prompt')],
        ),
      ]);
      when(() => seat.loadedMessages).thenReturn(const []);

      await pumpSession(tester, session: _session('s-jump-pending'));

      await _openTranscriptMenu(tester, 'pending prompt');
      expect(isTpActionMenuOpen, isTrue);
      expect(find.text('Jump to user message'), findsNothing);
    });

    testWidgets('assistant-only runtime window still offers loaded users', (
      tester,
    ) async {
      runtime.setMessages([
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: [AiTextPart(text: 'reply only')],
        ),
      ]);
      when(() => seat.loadedMessages).thenReturn([
        AiMessage(
          id: 'u0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'old prompt')],
        ),
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: [AiTextPart(text: 'reply only')],
        ),
      ]);

      await pumpSession(tester, session: _session('s-jump-loaded'));

      await _openTranscriptMenu(tester, 'reply only');
      expect(isTpActionMenuOpen, isTrue);
      expect(find.text('Jump to user message'), findsOneWidget);

      await tester.tap(find.text('Jump to user message'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(TpDialog),
          matching: find.text('old prompt'),
        ),
        findsOneWidget,
      );
    });
  });
}

/// `SessionChatMessageArea` reads the non-nullable `sessionScrollAnchors`
/// field, so the mock must provide a real empty map instead of mocktail's
/// implicit null.
class _MockChatCubit extends Mock implements ChatCubit {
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

  // The rewind host primes on mount; a mocktail null would log a type error.
  @override
  Future<void> prepareRewindFor(AppSession session, String memberId) async {}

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

class _FakeFailedMessageStore extends Fake implements FailedMessageStore {}

void _stubCubit<TState>(Cubit<TState> cubit, TState state) {
  when(() => cubit.state).thenReturn(state);
  when(() => cubit.stream).thenAnswer((_) => Stream<TState>.empty());
}

AppSession _session(String sessionId) => AppSession(
  sessionId: sessionId,
  workspaceId: 'ws-1',
  folders: const [WorkspaceFolder(path: '/work')],
  cli: CliTool.claude,
  createdAt: 1,
);

/// Right-click the given message text to surface the transcript context menu.
Future<void> _openTranscriptMenu(WidgetTester tester, String text) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.text(text)),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await tester.pump();
  await gesture.up();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _noopRun({
  required String sessionId,
  required String memberId,
  required String userMessageId,
  required String text,
  required void Function(EditPhase phase) onPhase,
  required bool Function() aborted,
}) async {}
