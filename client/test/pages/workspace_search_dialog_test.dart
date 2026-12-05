import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/automation_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_search_dialog.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/search/multi_root_content_search.dart';
import 'package:teampilot/services/search/workspace_search_indexes.dart';
import 'package:teampilot/theme/app_typography_scale.dart';

import '../support/post_frame_test_harness.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

AppSession _session(
  String id,
  String display, {
  int createdAt = 1000,
  int updatedAt = 0,
}) {
  return AppSession(
    sessionId: id,
    workspaceId: 'ws-1',
    display: display,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

/// Test host for the dialog: localizations + TpTheme + the cubits
/// [SidebarSessionTile] reads (ChatCubit, AgentAttentionCubit, AutomationCubit,
/// SessionRepository).
Widget _host({
  required Workspace workspace,
  required List<AppSession> sessions,
  required ChatCubit chatCubit,
  required AgentAttentionCubit attentionCubit,
  required AutomationCubit automationCubit,
  required SessionRepository sessionRepo,
  required WorkbenchCubit workbenchCubit,
}) {
  final theme = ThemeData(useMaterial3: true);
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    locale: const Locale('en'),
    theme: theme,
    home: TpTheme(
      data: TpThemeData.fromColorScheme(
        theme.colorScheme,
        scale: 1.0,
        controlScale: AppTypographyScale.standard.multiplier,
      ),
      child: MultiRepositoryProvider(
        providers: [
          RepositoryProvider<SessionRepository>.value(value: sessionRepo),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: chatCubit),
            BlocProvider.value(value: attentionCubit),
            BlocProvider.value(value: automationCubit),
            BlocProvider.value(value: workbenchCubit),
          ],
          child: Scaffold(
            // The real app mounts the dialog inside showTpDialog, whose Dialog /
            // fullscreen Material provides the Material ancestor TextField and
            // TpHover's ink splashes require. Scaffold stands in for it here.
            body: WorkspaceSearchDialog(
              workspace: workspace,
              sessions: sessions,
              indexes: WorkspaceSearchIndexes(
                registry: AgentCatalog.instance,
                storage: buildTestHomeStorage(),
              ),
              slices: [
                ContentSearchSlice(
                  fs: LocalFilesystem(),
                  root: workspace.firstFolderPath,
                  label: 'fixture',
                ),
              ],
              emptyTitleFallback: 'New Chat',
              onOpenSession: (_) {},
              onOpenFile: (_) {},
            ),
          ),
        ),
      ),
    ),
  );
}

/// Pumps [widget] inside a real-async zone so the dialog's background index
/// warm (real filesystem probes against test app data) completes, then settles
/// back into fake-async pumps for the test body.
Future<void> _pumpDialog(WidgetTester tester, Widget widget) async {
  await tester.runAsync(() async {
    await tester.pumpWidget(widget);
    await tester.pump();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await tester.pump();
  });
  await tester.pump();
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets('renders search field, filter chips, and recent sessions', (
    tester,
  ) async {
    final workspace = Workspace(workspaceId: 'ws-1', createdAt: 1);
    final sessions = [
      _session('s1', 'Flutter test runner', updatedAt: 2000),
      _session('s2', 'Codex review', updatedAt: 1000),
    ];
    final sessionRepo = SessionRepository(
      registry: AgentCatalog.instance,
      storage: buildTestHomeStorage(),
    );
    final attention = AgentAttentionCubit(pruneInterval: null);
    final automation = testAutomationCubit(sessionRepository: sessionRepo);
    final workbench = WorkbenchCubit();
    final chatCubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: () => 'claude',
      storage: buildTestHomeStorage(),
      automationRepository: testAutomationRepository(),
      sessionRepository: sessionRepo,
      agentAttentionCubit: attention,
    );
    chatCubit.ingestWorkspaceSessionSnapshot(
      workspaces: [workspace],
      sessions: sessions,
    );
    addTearDown(chatCubit.close);
    addTearDown(attention.close);
    addTearDown(automation.close);
    addTearDown(workbench.close);

    await _pumpDialog(
      tester,
      _host(
        workspace: workspace,
        sessions: sessions,
        chatCubit: chatCubit,
        attentionCubit: attention,
        automationCubit: automation,
        sessionRepo: sessionRepo,
        workbenchCubit: workbench,
      ),
    );

    // Search field pinned to the top plus the three filter chips.
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Tasks'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);

    // Empty query → recent sessions (rendered through SidebarSessionTile).
    expect(find.text('Recent sessions'), findsOneWidget);
    expect(find.text('Flutter test runner'), findsOneWidget);
    expect(find.text('Codex review'), findsOneWidget);
  });

  testWidgets(
    'query shows merged conversations; filter chips switch sections',
    (tester) async {
      final workspace = Workspace(workspaceId: 'ws-1', createdAt: 1);
      final sessions = [_session('s1', 'Flutter test runner', updatedAt: 2000)];
      final sessionRepo = SessionRepository(
        registry: AgentCatalog.instance,
        storage: buildTestHomeStorage(),
      );
      final attention = AgentAttentionCubit(pruneInterval: null);
      final automation = testAutomationCubit(sessionRepository: sessionRepo);
      final workbench = WorkbenchCubit();
      final chatCubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'claude',
        storage: buildTestHomeStorage(),
        automationRepository: testAutomationRepository(),
        sessionRepository: sessionRepo,
        agentAttentionCubit: attention,
      );
      chatCubit.ingestWorkspaceSessionSnapshot(
        workspaces: [workspace],
        sessions: sessions,
      );
      addTearDown(chatCubit.close);
      addTearDown(attention.close);
      addTearDown(automation.close);
      addTearDown(workbench.close);

      await _pumpDialog(
        tester,
        _host(
          workspace: workspace,
          sessions: sessions,
          chatCubit: chatCubit,
          attentionCubit: attention,
          automationCubit: automation,
          sessionRepo: sessionRepo,
          workbenchCubit: workbench,
        ),
      );

      // A title match surfaces under the merged 对话 group.
      await tester.enterText(find.byType(TextField), 'flutter');
      await tester.pump(const Duration(milliseconds: 250)); // debounce
      await tester.pump();

      expect(find.text('Conversations'), findsOneWidget);
      expect(find.text('Recent sessions'), findsNothing);
      expect(find.text('Flutter test runner'), findsOneWidget);

      // 文件 filter hides the conversations group; nothing matches → empty state.
      await tester.tap(find.text('Files'));
      await tester.pump();
      expect(find.text('No matches'), findsOneWidget);
      expect(find.text('Conversations'), findsNothing);

      // 全部 restores the conversations group.
      await tester.tap(find.text('All'));
      await tester.pump();
      expect(find.text('Conversations'), findsOneWidget);
    },
  );

  testWidgets('show more expands the recent section and disappears', (
    tester,
  ) async {
    final workspace = Workspace(workspaceId: 'ws-1', createdAt: 1);
    final sessions = [
      for (var i = 0; i < 10; i++)
        _session('s$i', 'Session $i', createdAt: 1000 + i),
    ];
    final sessionRepo = SessionRepository(
      registry: AgentCatalog.instance,
      storage: buildTestHomeStorage(),
    );
    final attention = AgentAttentionCubit(pruneInterval: null);
    final automation = testAutomationCubit(sessionRepository: sessionRepo);
    final workbench = WorkbenchCubit();
    final chatCubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: () => 'claude',
      storage: buildTestHomeStorage(),
      automationRepository: testAutomationRepository(),
      sessionRepository: sessionRepo,
      agentAttentionCubit: attention,
    );
    chatCubit.ingestWorkspaceSessionSnapshot(
      workspaces: [workspace],
      sessions: sessions,
    );
    addTearDown(chatCubit.close);
    addTearDown(attention.close);
    addTearDown(automation.close);
    addTearDown(workbench.close);

    await _pumpDialog(
      tester,
      _host(
        workspace: workspace,
        sessions: sessions,
        chatCubit: chatCubit,
        attentionCubit: attention,
        automationCubit: automation,
        sessionRepo: sessionRepo,
        workbenchCubit: workbench,
      ),
    );

    // Recent sessions capped at 8 of 10 → the show-more link is visible and the
    // two least-recent sessions are hidden.
    expect(find.text('Show more results'), findsOneWidget);
    expect(find.text('Session 1'), findsNothing);

    // Expanding reveals everything and removes the link.
    await tester.tap(find.text('Show more results'));
    await tester.pump();
    expect(find.text('Show more results'), findsNothing);
    expect(find.text('Session 1'), findsOneWidget);
    expect(find.text('Session 0'), findsOneWidget);
  });

  testWidgets('file search lists matches from every workspace folder', (
    tester,
  ) async {
    final dirA = Directory.systemTemp.createTempSync('tp_ws_a_');
    final dirB = Directory.systemTemp.createTempSync('tp_ws_b_');
    addTearDown(() {
      dirA.deleteSync(recursive: true);
      dirB.deleteSync(recursive: true);
    });
    File('${dirA.path}/alpha.dart').writeAsStringSync('');
    File('${dirB.path}/beta.dart').writeAsStringSync('');
    final workspace = Workspace(
      workspaceId: 'ws-1',
      folders: [
        WorkspaceFolder(path: dirA.path),
        WorkspaceFolder(path: dirB.path),
      ],
      createdAt: 1,
    );
    final sessionRepo = SessionRepository(
      registry: AgentCatalog.instance,
      storage: buildTestHomeStorage(),
    );
    final attention = AgentAttentionCubit(pruneInterval: null);
    final automation = testAutomationCubit(sessionRepository: sessionRepo);
    final workbench = WorkbenchCubit();
    final chatCubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: () => 'claude',
      storage: buildTestHomeStorage(),
      automationRepository: testAutomationRepository(),
      sessionRepository: sessionRepo,
      agentAttentionCubit: attention,
    );
    chatCubit.ingestWorkspaceSessionSnapshot(
      workspaces: [workspace],
      sessions: const [],
    );
    addTearDown(chatCubit.close);
    addTearDown(attention.close);
    addTearDown(automation.close);
    addTearDown(workbench.close);

    await _pumpDialog(
      tester,
      _host(
        workspace: workspace,
        sessions: const [],
        chatCubit: chatCubit,
        attentionCubit: attention,
        automationCubit: automation,
        sessionRepo: sessionRepo,
        workbenchCubit: workbench,
      ),
    );

    // Real-async like [_pumpDialog]: the debounced search awaits index
    // freshness probes (real IO), which never complete under fake-async pumps.
    await tester.runAsync(() async {
      await tester.enterText(find.byType(TextField), 'dart');
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();
    await tester.pump();

    // Both folders' files are listed (name + relative-path columns).
    expect(find.text('alpha.dart'), findsWidgets);
    expect(find.text('beta.dart'), findsWidgets);
    // Multi-folder: each folder carries a group header with its basename.
    expect(
      find.text(dirA.path.split(Platform.pathSeparator).last),
      findsOneWidget,
    );
    expect(
      find.text(dirB.path.split(Platform.pathSeparator).last),
      findsOneWidget,
    );
  });
}
