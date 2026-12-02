import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/ai_feature_settings_cubit.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_tab.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/ai_feature_setting.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/failed_message_record.dart';
import 'package:teampilot/models/landing_launch_context.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/simple_launch_identity.dart';
import 'package:teampilot/models/team_generation_settings.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_session_actions.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_landing_generation_submit.dart';
import 'package:teampilot/repositories/session_repository_fs.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_coordinator.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_store.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/chat_tab_info.dart';
import 'package:teampilot/services/chat/session/session_create_request.dart';
import 'package:teampilot/services/chat/session/session_open_status.dart';
import 'package:teampilot/services/chat/team_generation/generated_team_commit_service.dart';
import 'package:teampilot/services/chat/team_generation/generated_team_plan_validator.dart';
import 'package:teampilot/services/chat/team_generation/models/team_generation_job.dart';
import 'package:teampilot/services/chat/team_generation/models/team_target_probe.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_cleanup_service.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_compatibility.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_coordinator.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_handoff_service.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_job_store.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_session_port.dart';
import 'package:teampilot/services/chat/team_generation/team_generation_settings_store.dart';
import 'package:teampilot/services/chat/team_generation/team_target_probe_service.dart';
import 'package:teampilot/services/expert_hub/local_expert_store.dart';
import 'package:teampilot/services/git/auto_worktree_plan.dart';
import 'package:teampilot/services/git/git_worktree_service.dart';
import 'package:teampilot/services/workbench/workbench_chat_bridge.dart';
import 'package:teampilot/services/notification/notification_recorder.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';

import '../../../support/in_memory_filesystem.dart';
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

  testWidgets(
    'a stopped auto-worktree gate marks the pending history record failed',
    (tester) async {
      final harness = await _pumpLandingMessageHarness(tester);
      const text = 'Ship the landing gate';

      final submitted = await tester.runAsync(
        () => submitWorkspaceLandingMessage(
          tester.element(find.byKey(harness.contextKey)),
          harness.workspace,
          launch: const LandingLaunchContext(isPersonal: false),
          message: text,
          autoCreateWorktree: true,
        ),
      );

      expect(submitted, isFalse);
      expect(harness.chat.failedPending, [harness.chat.pending]);
      expect(harness.chat.pending?.text, text);
      expect(harness.chat.enqueued, isEmpty);
      expect(harness.chat.discarded, hasLength(1));
      expect(harness.chat.state.pendingLandingPrompts, isEmpty);
      expect(harness.chat.state.sessionLaunchError, isNull);
      expect(harness.recorder.records, isEmpty);
    },
  );

  testWidgets('a stopped auto-worktree gate keeps the ACP prompt bubble', (
    tester,
  ) async {
    final harness = await _pumpLandingMessageHarness(tester, stageAcp: true);
    const text = 'Ship the landing gate';

    final submitted = await tester.runAsync(
      () => submitWorkspaceLandingMessage(
        tester.element(find.byKey(harness.contextKey)),
        harness.workspace,
        launch: const LandingLaunchContext(isPersonal: false),
        message: text,
        autoCreateWorktree: true,
      ),
    );

    expect(submitted, isFalse);
    expect(harness.chat.persistCalls, 0);
    expect(harness.chat.failedPending, isEmpty);
    expect(harness.chat.enqueued, isEmpty);
    expect(harness.chat.discarded, hasLength(1));
    expect(harness.chat.state.pendingLandingPrompts.values, contains(text));
    expect(harness.chat.state.sessionLaunchError, isNull);
    expect(harness.recorder.records, isEmpty);
  });

  testWidgets(
    'generation Stop before add exits does not connect and keeps the prompt',
    (tester) async {
      const workflowId = 'workflow-gate-stop';
      const text = 'Plan the release in a worktree';
      final sessionId = teamGenerationSessionUuid(workflowId, 'builder');
      final addStarted = Completer<void>();
      final addResult = Completer<WorktreeAddLog>();
      final workspace = Workspace(
        workspaceId: 'ws1',
        folders: const [WorkspaceFolder(path: '/proj', targetId: 'local')],
        createdAt: 1,
        updatedAt: 1,
      );
      final preset = CliPreset(
        id: 'generator',
        name: 'Generator',
        cli: AgentId('claude'),
        provider: 'official',
        model: 'strong',
        createdAt: 1,
        updatedAt: 1,
      );
      final built = (await tester.runAsync(
        () => _generationCoordinator(
          workspace: workspace,
          preset: preset,
          workflowId: workflowId,
        ),
      ))!;
      final chat = _GateStopChatCubit();
      final features = _MockAiFeatureSettingsCubit();
      final providers = _MockAppProviderCubit();
      final presets = _MockCliPresetsCubit();
      final contextKey = GlobalKey();
      addTearDown(chat.close);
      when(() => features.state).thenReturn(
        AiFeatureSettingsState(
          settings: {
            AiFeatureId.teamGenerate: AiFeatureSetting(
              activePresetId: preset.id,
              cli: preset.cli,
              providerId: preset.provider,
              model: preset.model,
            ),
          },
        ),
      );
      when(() => features.stream).thenAnswer((_) => const Stream.empty());
      when(() => providers.state).thenReturn(const AppProviderState());
      when(() => providers.stream).thenAnswer((_) => const Stream.empty());
      when(() => presets.state).thenReturn(CliPresetsState(presets: [preset]));
      when(() => presets.stream).thenAnswer((_) => const Stream.empty());

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: AgentCatalogScope(
            registry: AgentCatalog.instance,
            child: MultiProvider(
              providers: [
                RepositoryProvider<TeamGenerationCoordinator>.value(
                  value: built.coordinator,
                ),
                BlocProvider<ChatCubit>.value(value: chat),
                BlocProvider<AiFeatureSettingsCubit>.value(value: features),
                BlocProvider<AppProviderCubit>.value(value: providers),
                BlocProvider<CliPresetsCubit>.value(value: presets),
              ],
              child: Builder(builder: (context) => SizedBox(key: contextKey)),
            ),
          ),
        ),
      );

      final submitted = submitWorkspaceLandingGeneration(
        tester.element(find.byKey(contextKey)),
        workspace,
        launch: const LandingLaunchContext(
          isPersonal: false,
          generateLaunch: true,
        ),
        message: text,
        autoWorktree: const AutoWorktreePlan(
          mainRepoPath: '/repo',
          baseOid: 'abc',
          branch: 'wt-abcdef',
          worktreePath: '/tp/worktrees/teampilot/wt-abcdef',
        ),
        worktreeAdd: (_) {
          if (!addStarted.isCompleted) addStarted.complete();
          return addResult.future;
        },
      );
      final started = await Future.any<Object?>([
        addStarted.future.then((_) => 'started'),
        submitted.then((value) => value),
      ]);
      expect(started, 'started', reason: 'worktree add did not start');
      chat.endOperatorDeliveryInFlight(sessionId);
      addResult.complete(const WorktreeAddLog(ok: true, log: 'created'));
      expect(await submitted, isFalse);

      final job = await built.jobStore.read(workspace.workspaceId, workflowId);
      expect(chat.enqueued, isEmpty);
      expect(chat.discarded, [sessionId]);
      expect(chat.state.pendingLandingPrompts[sessionId], text);
      expect(chat.state.sessionLaunchError, isNull);
      expect(job, isNotNull);
      expect(job!.phase, TeamGenerationPhase.cancelled);
      expect(job.isActive, isFalse);
      expect(built.port.reachedKickoff, isFalse);
    },
  );
}

class _MockAiFeatureSettingsCubit extends Mock
    implements AiFeatureSettingsCubit {}

class _MockAppProviderCubit extends Mock implements AppProviderCubit {}

class _MockCliPresetsCubit extends Mock implements CliPresetsCubit {}

class _LandingMessageHarness {
  _LandingMessageHarness({
    required this.chat,
    required this.workspace,
    required this.contextKey,
    required this.recorder,
  });

  final _GateStopChatCubit chat;
  final Workspace workspace;
  final GlobalKey contextKey;
  final _RecordingNotificationRecorder recorder;
}

Future<_LandingMessageHarness> _pumpLandingMessageHarness(
  WidgetTester tester, {
  bool stageAcp = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final sessionPreferences = SessionPreferencesCubit(
    cliToolRegistry: AgentCatalog.instance,
    repository: SessionPreferencesRepository(prefs),
  );
  final chat = _GateStopChatCubit(stageAcp: stageAcp);
  final workbench = WorkbenchCubit();
  final bridge = WorkbenchChatBridge(workbench: workbench, chat: chat);
  final recorder = _RecordingNotificationRecorder();
  final repo = SessionRepository(
    registry: AgentCatalog.instance,
    rootDir: '/teampilot',
    storage: testHomeStorage,
  );
  final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
  final contextKey = GlobalKey();
  addTearDown(sessionPreferences.close);
  addTearDown(chat.close);
  addTearDown(workbench.close);
  NotificationRecorder.install(recorder);
  workbench.port = bridge;
  chat.workbenchPort = bridge;
  chat.onSessionTabOpened = bridge.onSessionTabOpened;

  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      home: MultiRepositoryProvider(
        providers: [RepositoryProvider<SessionRepository>.value(value: repo)],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ChatCubit>.value(value: chat),
            BlocProvider<WorkbenchCubit>.value(value: workbench),
            BlocProvider<SessionPreferencesCubit>.value(
              value: sessionPreferences,
            ),
          ],
          child: Builder(builder: (context) => SizedBox(key: contextKey)),
        ),
      ),
    ),
  );

  return _LandingMessageHarness(
    chat: chat,
    workspace: workspace,
    contextKey: contextKey,
    recorder: recorder,
  );
}

class _GateStopChatCubit extends ChatCubit {
  _GateStopChatCubit({this.stageAcp = false})
    : super(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
      );

  final bool stageAcp;
  final enqueued = <String>[];
  final discarded = <String>[];
  final failedPending = <FailedMessageRecord>[];
  FailedMessageRecord? pending;
  var persistCalls = 0;

  @override
  Future<void> applyFirstPromptTitle(
    String sessionId,
    String firstPrompt, {
    bool allowTeamGeneration = false,
  }) async {}

  @override
  Future<SessionOpenStatus> requestCreateAndOpenSession(
    SessionCreateRequest request,
  ) async {
    final sessionId = request.fixedSessionId!;
    final session = AppSession(
      sessionId: sessionId,
      workspaceId: request.workspace.workspaceId,
      createdAt: 1,
      protocol: stageAcp ? AgentProtocol.acp : AgentProtocol.tui,
    );
    final tab = ChatTab(
      info: ChatTabInfo(id: sessionId, title: 'Chat', subtitle: ''),
      cliTeamName: '',
      workspaceId: request.workspace.workspaceId,
    );
    tab.persistedSession = session;
    tabStore.registerSession(tab);
    return SessionOpenStatus.opened;
  }

  @override
  Future<FailedMessageRecord?> persistHistoryPending({
    required String workspaceId,
    required String sessionId,
    required String memberId,
    required String text,
    String? deliveryId,
    bool preserveText = false,
  }) async {
    persistCalls++;
    final record = FailedMessageRecord(
      id: 'pending-1',
      text: preserveText ? text : text.trim(),
      createdAt: DateTime.utc(2026),
    );
    pending = record;
    return record;
  }

  @override
  Future<void> markHistoryPendingFailed({
    required String workspaceId,
    required String sessionId,
    required String memberId,
    required FailedMessageRecord record,
  }) async {
    failedPending.add(record);
  }

  @override
  Future<void> enqueueDeferredCreateConnect(String sessionId) async {
    enqueued.add(sessionId);
  }

  @override
  void discardDeferredCreateConnect(String sessionId) {
    discarded.add(sessionId);
  }
}

class _GenerationBuilt {
  _GenerationBuilt({
    required this.coordinator,
    required this.jobStore,
    required this.port,
  });

  final TeamGenerationCoordinator coordinator;
  final TeamGenerationJobStore jobStore;
  final _GateSessionPort port;
}

Future<_GenerationBuilt> _generationCoordinator({
  required Workspace workspace,
  required CliPreset preset,
  required String workflowId,
}) async {
  final fs = InMemoryFilesystem();
  final layout = WorkspaceLayout(teampilotRoot: '/tp', fs: fs);
  final jobStore = TeamGenerationJobStore(
    fs: fs,
    layout: layout,
    storage: testHomeStorage,
  );
  final settingsStore = TeamGenerationSettingsStore(
    fs: fs,
    pathOverride: '/tp/settings.json',
    storage: testHomeStorage,
  );
  await settingsStore.save(
    TeamGenerationSettings(
      teamMode: TeamMode.mixed,
      modelPool: [
        GenerateModelPoolEntry(
          id: preset.id,
          cli: preset.cli,
          provider: preset.provider,
          model: preset.model,
          effort: preset.effort,
        ),
      ],
    ),
  );
  final port = _GateSessionPort();
  final promptStore = MemoryPromptDeliveryStore();
  final promptCoordinator = PromptDeliveryCoordinator(
    store: promptStore,
    commands: _IdlePromptCommands(),
  );
  final profileRepository = testLaunchProfileRepository(
    await Directory.systemTemp.createTemp('team_generation_profiles_stop_'),
  );
  final coordinator = TeamGenerationCoordinator(
    jobStore: jobStore,
    settingsStore: settingsStore,
    sessionPort: port,
    compatibility: TeamGenerationCompatibility(registry: AgentCatalog.instance),
    probeService: TeamTargetProbeService(runner: _IdleProbeRunner()),
    planValidator: GeneratedTeamPlanValidator(),
    handoffService: TeamGenerationHandoffService(
      jobStore: jobStore,
      sessionPort: port,
      promptCoordinator: promptCoordinator,
      promptStore: promptStore,
    ),
    cleanupService: TeamGenerationCleanupService(
      jobStore: jobStore,
      sessionPort: port,
      revokeToken: (_) {},
    ),
    commitService: GeneratedTeamCommitService(
      jobStore: jobStore,
      expertStore: LocalExpertStore(fs: fs, dirOverride: '/tp/experts'),
      profileRepository: profileRepository,
      sessionRepository: SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: '/teampilot',
        storage: testHomeStorage,
      ),
      resourceProvisioner: _IdleProvisioner(),
      publisher: _IdlePublisher(),
    ),
    uuidFactory: () => workflowId,
    presets: () => [preset],
    workspaceResolver: (_) async => workspace,
  );
  return _GenerationBuilt(
    coordinator: coordinator,
    jobStore: jobStore,
    port: port,
  );
}

class _GateSessionPort implements TeamGenerationSessionPort {
  var reachedKickoff = false;

  @override
  Future<SessionPortOpenResult> createBuilder({
    required Workspace workspace,
    required SimpleLaunchIdentity identity,
    required String projectFolderPath,
    required String workingDirectoryPath,
    required String workflowId,
    required String fixedSessionId,
    required String expertKey,
    String emptyDisplayTitleFallback = 'Team Builder',
    bool preserveWorkbenchView = true,
    bool scheduleConnect = true,
  }) async =>
      SessionPortOpenResult(status: 'opened', sessionId: fixedSessionId);

  @override
  Future<SessionPortOpenResult> createDestination({
    required Workspace workspace,
    required TeamProfile team,
    required String projectFolderPath,
    required String workingDirectoryPath,
    required String fixedSessionId,
  }) => throw StateError('destination');

  @override
  Future<SessionPortOpenResult> open(String sessionId) =>
      throw StateError('open');

  @override
  Future<void> select(String sessionId) async {}

  @override
  Future<void> applyFirstPromptTitle(
    String sessionId,
    String firstPrompt,
  ) async {}

  @override
  Future<AppSession?> sessionById(String sessionId) async => null;

  @override
  Future<void> waitForInputReady(
    String sessionId,
    String memberId, {
    required bool directToPty,
  }) async {
    reachedKickoff = true;
  }

  @override
  Future<void> persistHistoryPending(
    String sessionId,
    String memberId,
    String text, {
    required String deliveryId,
  }) async {
    reachedKickoff = true;
  }

  @override
  Future<PortDeliveryOutcome> deliverTracked(
    String sessionId,
    String memberId,
    String text, {
    required bool directToPty,
    required String deliveryId,
  }) async {
    reachedKickoff = true;
    return const PortDeliveryOutcome(result: 'failed');
  }

  @override
  Future<bool> deleteBuilder(String sessionId, String workflowId) async =>
      false;

  @override
  Stream<PortActivity> activityStream(String sessionId) =>
      Stream.value(PortActivity(sessionId: sessionId, readyToChat: false));
}

class _IdlePromptCommands implements PromptDeliveryCommands {
  @override
  Future<void> stage(
    PromptDelivery delivery, {
    required bool Function() canExecute,
  }) async {}

  @override
  Future<PromptSubmissionResult> submit(
    PromptDelivery delivery, {
    required bool Function() canExecute,
    bool Function()? isAcked,
  }) async => PromptSubmissionResult.submitted;
}

class _IdlePublisher implements GeneratedTeamStatePublisher {
  @override
  Future<void> publish({
    required TeamProfile team,
    required Workspace workspace,
  }) async {}
}

class _IdleProvisioner implements TeamProfileResourceProvisioner {
  @override
  Future<void> provision(TeamProfile team) async {}
}

class _IdleProbeRunner implements TeamTargetProbeRunner {
  @override
  Future<TeamTargetProbe> probe({
    required Workspace workspace,
    required String targetId,
    required Set<String> cliValues,
  }) async => TeamTargetProbe(
    targetId: targetId,
    status: TeamTargetProbeStatus.available,
    folderIds: const [],
    cliProbes: const [],
  );
}
