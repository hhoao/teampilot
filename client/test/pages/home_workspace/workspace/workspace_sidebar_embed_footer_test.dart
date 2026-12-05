import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/automation_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/member_presence_cubit.dart';
import 'package:teampilot/cubits/session_groups_cubit.dart';
import 'package:teampilot/cubits/shortcut_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/worktree_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_sidebar.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/utils/ui/app_keys.dart';

import '../../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

final _workspace = Workspace(
  workspaceId: 'ws-1',
  folders: const [WorkspaceFolder(path: '/tmp/ws-1')],
  createdAt: 1,
);

void main() {
  late ChatCubit chatCubit;
  late AutomationCubit automationCubit;
  late WorktreeCubit worktreeCubit;
  late AgentAttentionCubit attentionCubit;
  late SessionRepository sessionRepository;

  setUp(() {
    setUpTestAppStorage();
    sessionRepository = SessionRepository(
      registry: AgentCatalog.instance,
      storage: testHomeStorage,
    );
    chatCubit = testChatCubit(
      executableResolver: () => 'claude',
      sessionRepository: sessionRepository,
    );
    automationCubit = testAutomationCubit();
    worktreeCubit = WorktreeCubit(storage: testHomeStorage);
    attentionCubit = AgentAttentionCubit(pruneInterval: null);
  });

  tearDown(() async {
    if (!chatCubit.isClosed) await chatCubit.close();
    if (!automationCubit.isClosed) await automationCubit.close();
    if (!worktreeCubit.isClosed) await worktreeCubit.close();
    if (!attentionCubit.isClosed) await attentionCubit.close();
    tearDownTestAppStorage();
  });

  Future<void> pumpSidebar(
    WidgetTester tester, {
    bool embedFooter = true,
  }) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<SessionRepository>.value(
                value: sessionRepository,
              ),
            ],
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ChatCubit>(lazy: false, create: (_) => chatCubit),
                BlocProvider(
                  create: (_) => MemberPresenceCubit(
                    executionCapabilities:
                        AgentCatalog.instance.executionCapabilities,
                    storage: testHomeStorage,
                  ),
                ),
                BlocProvider<WorkbenchCubit>(create: (_) => WorkbenchCubit()),
                BlocProvider<AutomationCubit>.value(value: automationCubit),
                BlocProvider<WorktreeCubit>.value(value: worktreeCubit),
                BlocProvider<AgentAttentionCubit>.value(value: attentionCubit),
                BlocProvider<SessionGroupsCubit>(
                  create: (_) => SessionGroupsCubit(storage: testHomeStorage),
                ),
                BlocProvider(
                  create: (_) => ShortcutCubit(storage: testHomeStorage),
                ),
              ],
              child: SizedBox(
                width: 320,
                height: 1000,
                child: WorkspaceSidebar(
                  workspace: _workspace,
                  tabScopeId: 'ws-1',
                  embedFooter: embedFooter,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('shows search as a standalone tile below new conversation', (
    tester,
  ) async {
    await pumpSidebar(tester);

    final newChat = tester.getTopLeft(find.byKey(AppKeys.newChatSidebarTile));
    final search = tester.getTopLeft(find.byKey(AppKeys.searchSidebarTile));
    expect(find.byKey(AppKeys.searchSidebarTile), findsOneWidget);
    expect(search.dy, greaterThan(newChat.dy));
  });

  testWidgets('shows workspace management tile when embedFooter is true', (
    tester,
  ) async {
    await pumpSidebar(tester, embedFooter: true);

    expect(
      find.byKey(AppKeys.homeWorkspaceWorkspaceManagementTile),
      findsOneWidget,
    );
  });

  testWidgets('hides workspace management tile when embedFooter is false', (
    tester,
  ) async {
    await pumpSidebar(tester, embedFooter: false);

    expect(
      find.byKey(AppKeys.homeWorkspaceWorkspaceManagementTile),
      findsNothing,
    );
  });
}
