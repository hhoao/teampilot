import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_tab.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/landing_launch_context.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_session_actions.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_landing_generation_submit.dart';
import 'package:teampilot/repositories/session_repository_fs.dart';
import 'package:teampilot/services/workbench/workbench_chat_bridge.dart';
import 'package:teampilot/services/notification/notification_recorder.dart';

import '../../../support/post_frame_test_harness.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

class _RecordingChatCubit extends ChatCubit {
  _RecordingChatCubit({this.failRename = false})
    : super(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
      );

  final bool failRename;
  final prompts = <(String, String)>[];

  @override
  Future<void> applyFirstPromptTitle(
    String sessionId,
    String firstPrompt, {
    bool allowTeamGeneration = false,
  }) async {
    prompts.add((sessionId, firstPrompt));
    if (failRename) throw StateError('rename failed');
  }
}

class _FailingSessionRepository extends SessionRepository {
  _FailingSessionRepository()
    : super(registry: AgentCatalog.instance, storage: buildTestHomeStorage());

  @override
  Future<SessionRepositoryFs> fs() async {
    throw StateError('storage unavailable');
  }
}

class _RecordingNotificationRecorder implements NotificationRecorder {
  final records = <({String message, TpToastVariant variant})>[];

  @override
  void record({
    required String message,
    required TpToastVariant variant,
    String title = '',
    String payload = '',
  }) {
    records.add((message: message, variant: variant));
  }
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(() {
    NotificationRecorder.install(null);
    TpToast.dismiss();
    tearDownTestAppStorage();
  });

  test('existing-session request resolves the bound lead member', () {
    final team = TeamProfile(
      id: 'team-1',
      name: 'Team',
      members: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
    );
    final session = AppSession(
      sessionId: 'sess-1',
      workspaceId: 'ws1',
      sessionTeam: team.id,
      createdAt: 1,
      members: const [
        SessionMemberBinding(rosterMemberId: 'team-lead', taskId: 'lead-task'),
      ],
    );
    final request = buildOpenExistingSessionRequest(
      session: session,
      team: team,
      emptyDisplayTitleFallback: 'New Chat',
    );

    expect(request.member?.id, 'team-lead');
    expect(request.member?.agentType, 'team-lead');
  });

  test(
    'applyLandingPromptTitleBestEffort forwards the landing prompt',
    () async {
      final chat = _RecordingChatCubit();
      addTearDown(chat.close);

      await applyLandingPromptTitleBestEffort(
        chatCubit: chat,
        sessionId: 'sess-1',
        prompt: 'fix the title',
      );

      expect(chat.prompts, [('sess-1', 'fix the title')]);
    },
  );

  test('applyLandingPromptTitleBestEffort swallows rename errors', () async {
    final chat = _RecordingChatCubit(failRename: true);
    addTearDown(chat.close);

    await expectLater(
      applyLandingPromptTitleBestEffort(
        chatCubit: chat,
        sessionId: 'sess-1',
        prompt: 'fix the title',
      ),
      completes,
    );

    expect(chat.prompts, [('sess-1', 'fix the title')]);
  });

  testWidgets(
    'generation without a coordinator reports a launch error without a plain session',
    (tester) async {
      final chat = _RecordingChatCubit();
      final contextKey = GlobalKey();
      final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
      addTearDown(chat.close);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: BlocProvider<ChatCubit>.value(
            value: chat,
            child: Builder(builder: (context) => SizedBox(key: contextKey)),
          ),
        ),
      );

      final submitted = await submitWorkspaceLandingGeneration(
        tester.element(find.byKey(contextKey)),
        workspace,
        launch: const LandingLaunchContext(
          isPersonal: false,
          generateLaunch: true,
        ),
        message: 'Plan the release',
      );

      expect(submitted, isFalse);
      expect(chat.prompts, isEmpty);
      expect(
        chat.state.sessionLaunchError,
        'Team generation is unavailable right now. Restart TeamPilot and try again.',
      );
    },
  );

  testWidgets('generation start failures never expose diagnostic details', (
    tester,
  ) async {
    final chat = _RecordingChatCubit();
    final error = StateError('internal path: /private/workflow.json');
    final stackTrace = StackTrace.current;
    Object? loggedError;
    StackTrace? loggedStackTrace;
    addTearDown(chat.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: BlocProvider<ChatCubit>.value(
          value: chat,
          child: Builder(
            builder: (context) {
              reportTeamGenerationStartFailure(
                chatCubit: context.read<ChatCubit>(),
                userMessage: context.l10n.team.generateErrorStartFailed,
                error: error,
                stackTrace: stackTrace,
                diagnosticLogger: (error, stackTrace) {
                  loggedError = error;
                  loggedStackTrace = stackTrace;
                },
              );
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    expect(
      chat.state.sessionLaunchError,
      'Team generation could not start. Try again.',
    );
    expect(chat.state.sessionLaunchError, isNot(contains('/private/')));
    expect(loggedError, same(error));
    expect(loggedStackTrace, same(stackTrace));
  });

  test('generation start failures log when user reporting is unavailable', () {
    final error = StateError('failure after navigation');
    final stackTrace = StackTrace.current;
    Object? loggedError;
    StackTrace? loggedStackTrace;

    reportTeamGenerationStartFailure(
      chatCubit: null,
      userMessage: null,
      error: error,
      stackTrace: stackTrace,
      diagnosticLogger: (error, stackTrace) {
        loggedError = error;
        loggedStackTrace = stackTrace;
      },
    );

    expect(loggedError, same(error));
    expect(loggedStackTrace, same(stackTrace));
  });

  test(
    'generation preflight codes map to localized copy with a safe fallback',
    () {
      final en = lookupAppLocalizations(const Locale('en'));
      final zh = lookupAppLocalizations(const Locale('zh'));

      expect(
        teamGenerationPreflightIssueMessage(en, 'description_required'),
        en.team.generateErrorDescriptionRequired,
      );
      expect(
        teamGenerationPreflightIssueMessage(en, 'model_pool_empty'),
        en.team.generateErrorPoolEmpty,
      );
      expect(
        {
          for (final code in const [
            'generator_launch_unsupported',
            'generator_session_unsupported',
            'generator_skill_unsupported',
            'generator_mcp_unsupported',
            'pool_launch_unsupported',
            'pool_session_unsupported',
          ])
            teamGenerationPreflightIssueMessage(en, code),
        },
        {en.team.generateErrorGeneratorUnsupported},
      );
      expect(
        teamGenerationPreflightIssueMessage(en, 'generator_not_configured'),
        en.team.generateErrorAiNotConfigured,
      );
      expect(
        {
          for (final code in const [
            'native_pool_cli_mismatch',
            'native_team_unsupported',
          ])
            teamGenerationPreflightIssueMessage(zh, code),
        },
        {zh.team.generateErrorNativeUnsupported},
      );
      expect(
        teamGenerationPreflightIssueMessage(zh, 'future_unknown_code'),
        zh.team.generateErrorStartFailed,
      );
      expect(
        teamGenerationPreflightIssueMessage(zh, 'future_unknown_code'),
        isNot(contains('future_unknown_code')),
      );
    },
  );

  testWidgets('generation wiring failures use the active locale', (
    tester,
  ) async {
    final chat = _RecordingChatCubit();
    final contextKey = GlobalKey();
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    addTearDown(chat.close);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: BlocProvider<ChatCubit>.value(
          value: chat,
          child: Builder(builder: (context) => SizedBox(key: contextKey)),
        ),
      ),
    );

    await submitWorkspaceLandingGeneration(
      tester.element(find.byKey(contextKey)),
      workspace,
      launch: const LandingLaunchContext(
        isPersonal: false,
        generateLaunch: true,
      ),
      message: 'Plan the release',
    );

    expect(chat.state.sessionLaunchError, '团队生成当前不可用。请重启 TeamPilot 后重试。');
  });

  testWidgets('referenceWorkspaceSession opens Landing with the session path', (
    tester,
  ) async {
    final chat = _RecordingChatCubit();
    final workbench = WorkbenchCubit();
    final bridge = WorkbenchChatBridge(workbench: workbench, chat: chat);
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: '/teampilot',
      storage: testHomeStorage,
    );
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final session = AppSession(
      sessionId: 'sess-1',
      workspaceId: workspace.workspaceId,
      createdAt: 1,
    );
    final contextKey = GlobalKey();
    late String expectedSessionPath;
    addTearDown(chat.close);
    addTearDown(workbench.close);
    workbench.port = bridge;
    chat.workbenchPort = bridge;
    workbench.openSession(workspace.workspaceId, 'existing');
    chat.applyState(chat.state.copyWith(workspaces: [workspace]));

    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        routerConfig: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => MultiRepositoryProvider(
                providers: [
                  RepositoryProvider<SessionRepository>.value(value: repo),
                ],
                child: BlocProvider<ChatCubit>.value(
                  value: chat,
                  child: Builder(
                    builder: (context) => SizedBox(key: contextKey),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    await tester.runAsync(() async {
      final fs = await repo.fs();
      expectedSessionPath = fs.layout.sessionDir(
        workspace.workspaceId,
        session.sessionId,
      );
      await referenceWorkspaceSession(
        tester.element(find.byKey(contextKey)),
        session,
      );
    });

    final center = workbench.centerFocusedStrip(workspace.workspaceId);
    expect(center.activeId, isNull);
    expect(center.order, [WorkbenchTabId.session('existing')]);
    expect(center.landingInitialText, '审查并继续完成该会话: $expectedSessionPath');
    expect(center.landingReferenceSessionId, session.sessionId);
  });

  testWidgets('referenceWorkspaceSession reports storage failures', (
    tester,
  ) async {
    final chat = _RecordingChatCubit();
    final workbench = WorkbenchCubit();
    final bridge = WorkbenchChatBridge(workbench: workbench, chat: chat);
    final recorder = _RecordingNotificationRecorder();
    final contextKey = GlobalKey();
    final session = AppSession(
      sessionId: 'sess-1',
      workspaceId: 'ws1',
      createdAt: 1,
    );
    addTearDown(chat.close);
    addTearDown(workbench.close);
    NotificationRecorder.install(recorder);
    workbench.port = bridge;
    chat.workbenchPort = bridge;
    workbench.openSession('ws1', 'existing');

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<SessionRepository>.value(
              value: _FailingSessionRepository(),
            ),
          ],
          child: BlocProvider<ChatCubit>.value(
            value: chat,
            child: Builder(builder: (context) => SizedBox(key: contextKey)),
          ),
        ),
      ),
    );

    await tester.runAsync(
      () => referenceWorkspaceSession(
        tester.element(find.byKey(contextKey)),
        session,
      ),
    );

    expect(workbench.centerActiveId('ws1'), WorkbenchTabId.session('existing'));
    expect(recorder.records, hasLength(1));
    expect(
      recorder.records.single.message,
      'Failed to prepare conversation reference',
    );
    expect(recorder.records.single.variant, TpToastVariant.error);
  });

  testWidgets(
    'deleting a referenced session clears Landing when its tab was never opened',
    (tester) async {
      late Directory tmp;
      late SessionRepository repo;
      late Workspace workspace;
      late AppSession session;
      await tester.runAsync(() async {
        tmp = await Directory.systemTemp.createTemp(
          'reference_session_delete_',
        );
        addTearDown(() => tmp.deleteSync(recursive: true));
        repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        workspace = await repo.createWorkspace([WorkspaceFolder(path: '/a')]);
        session = (await repo.createSession(
          workspace.workspaceId,
          sessionTeam: '',
          rosterMembers: const [],
        )).session;
      });
      final chat = _RecordingChatCubit();
      final workbench = WorkbenchCubit();
      final bridge = WorkbenchChatBridge(workbench: workbench, chat: chat);
      final contextKey = GlobalKey();
      addTearDown(chat.close);
      addTearDown(workbench.close);
      workbench.port = bridge;
      chat.workbenchPort = bridge;
      chat.applyState(
        chat.state.copyWith(workspaces: [workspace], sessions: [session]),
      );

      await tester.pumpWidget(
        MaterialApp.router(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => MultiRepositoryProvider(
                  providers: [
                    RepositoryProvider<SessionRepository>.value(value: repo),
                  ],
                  child: BlocProvider<ChatCubit>.value(
                    value: chat,
                    child: Builder(
                      builder: (context) => SizedBox(key: contextKey),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );

      await tester.runAsync(
        () => referenceWorkspaceSession(
          tester.element(find.byKey(contextKey)),
          session,
        ),
      );
      expect(
        workbench.centerLandingInitialText(workspace.workspaceId),
        isNotNull,
      );

      await tester.runAsync(() => chat.deleteSession(repo, session.sessionId));

      expect(workbench.centerLandingInitialText(workspace.workspaceId), isNull);
      expect(
        workbench.centerLandingReferenceSessionId(workspace.workspaceId),
        isNull,
      );
    },
  );

  testWidgets('new conversation from the narrow drawer closes it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final chat = _RecordingChatCubit();
    final workbench = WorkbenchCubit();
    final bridge = WorkbenchChatBridge(workbench: workbench, chat: chat);
    final layout = LayoutCubit();
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final contextKey = GlobalKey();
    addTearDown(chat.close);
    addTearDown(workbench.close);
    addTearDown(layout.close);
    workbench.port = bridge;
    chat.workbenchPort = bridge;
    chat.applyState(chat.state.copyWith(workspaces: [workspace]));
    layout.openMobileWorkspaceDrawer();
    expect(layout.state.preferences.sidebarVisible, isTrue);

    await tester.pumpWidget(
      TpTheme(
        data: TpThemeData.fromColorScheme(
          ThemeData(useMaterial3: true).colorScheme,
          scale: 1.0,
        ),
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ChatCubit>.value(value: chat),
            BlocProvider<WorkbenchCubit>.value(value: workbench),
            BlocProvider<LayoutCubit>.value(value: layout),
          ],
          child: TpSidebarProvider(
            mobileBreakpoint: 840,
            child: MaterialApp.router(
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: appLocalizationsSupportedLocales,
              routerConfig: GoRouter(
                routes: [
                  GoRoute(
                    path: '/',
                    builder: (context, state) => Builder(
                      builder: (context) => SizedBox(key: contextKey),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await showWorkspaceComposeLanding(
      tester.element(find.byKey(contextKey)),
      workspace,
      tabScopeId: workspace.workspaceId,
    );
    await tester.pump();

    expect(workbench.centerLandingActive(workspace.workspaceId), isTrue);
    expect(layout.state.preferences.sidebarVisible, isFalse);
    expect(layout.state.preferences.rightToolsVisible, isFalse);
  });

  testWidgets('session navigation keeps the docked sidebar on desktop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final layout = LayoutCubit();
    final workbench = WorkbenchCubit();
    final contextKey = GlobalKey();
    addTearDown(layout.close);
    addTearDown(workbench.close);
    layout.openMobileWorkspaceDrawer();
    expect(layout.state.preferences.sidebarVisible, isTrue);

    await tester.pumpWidget(
      TpTheme(
        data: TpThemeData.fromColorScheme(
          ThemeData(useMaterial3: true).colorScheme,
          scale: 1.0,
        ),
        child: MultiBlocProvider(
          providers: [
            BlocProvider<WorkbenchCubit>.value(value: workbench),
            BlocProvider<LayoutCubit>.value(value: layout),
          ],
          child: TpSidebarProvider(
            mobileBreakpoint: 840,
            child: MaterialApp(
              home: Builder(builder: (context) => SizedBox(key: contextKey)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    dismissMobileWorkspaceDrawerForNavigation(
      tester.element(find.byKey(contextKey)),
      workspaceId: 'ws1',
    );

    expect(layout.state.preferences.sidebarVisible, isTrue);
  });
}
