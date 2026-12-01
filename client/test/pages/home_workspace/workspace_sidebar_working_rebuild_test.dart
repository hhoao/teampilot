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
import 'package:teampilot/cubits/worktree_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_sidebar.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_sidebar_probe.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/repositories/keybinding_repository.dart';
import 'package:teampilot/widgets/session_working_spinner.dart';

import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

final _workspace = Workspace(
  workspaceId: 'ws-1',
  folders: const [WorkspaceFolder(path: '/tmp/ws-1')],
  createdAt: 1,
);

AppSession _session({
  required String id,
  String display = '',
  int createdAt = 1,
  int updatedAt = 1,
}) {
  return AppSession(
    sessionId: id,
    workspaceId: _workspace.workspaceId,
    folders: const [WorkspaceFolder(path: '/tmp/ws-1')],
    display: display,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

SidebarRebuildProbeState _probeState(WidgetTester tester, Key key) {
  return tester.state<SidebarRebuildProbeState>(find.byKey(key));
}

void main() {
  late ChatCubit chatCubit;
  late WorkbenchCubit workbenchCubit;
  late ShortcutCubit shortcutCubit;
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
    workbenchCubit = WorkbenchCubit();
    shortcutCubit = ShortcutCubit(
      storage: testHomeStorage,
      repository: KeybindingRepository(storage: testHomeStorage),
    );
    automationCubit = testAutomationCubit();
    worktreeCubit = WorktreeCubit(storage: testHomeStorage);
    attentionCubit = AgentAttentionCubit(pruneInterval: null);
  });

  tearDown(() async {
    if (!chatCubit.isClosed) await chatCubit.close();
    if (!workbenchCubit.isClosed) await workbenchCubit.close();
    if (!shortcutCubit.isClosed) await shortcutCubit.close();
    if (!automationCubit.isClosed) await automationCubit.close();
    if (!worktreeCubit.isClosed) await worktreeCubit.close();
    if (!attentionCubit.isClosed) await attentionCubit.close();
    tearDownTestAppStorage();
  });

  Future<void> pumpSidebar(WidgetTester tester) async {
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
              RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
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
                BlocProvider<WorkbenchCubit>.value(value: workbenchCubit),
                BlocProvider<ShortcutCubit>.value(value: shortcutCubit),
                BlocProvider<AutomationCubit>.value(value: automationCubit),
                BlocProvider<WorktreeCubit>.value(value: worktreeCubit),
                BlocProvider<AgentAttentionCubit>.value(value: attentionCubit),
                BlocProvider<SessionGroupsCubit>(
                  create: (_) => SessionGroupsCubit(storage: testHomeStorage),
                ),
              ],
              child: SizedBox(
                width: 320,
                height: 1000,
                child: WorkspaceSidebar(
                  workspace: _workspace,
                  tabScopeId: 'ws-1',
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

  testWidgets(
    'open strip visible when session tab is open in the workbench bar',
    (tester) async {
      chatCubit.emit(
        chatCubit.state.copyWith(
          sessions: [_session(id: 'a', display: 'Alpha')],
        ),
      );
      workbenchCubit.openSession(_workspace.workspaceId, 'a');
      await pumpSidebar(tester);
      expect(find.text('Open'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('workspace-running-session-a')),
        findsOneWidget,
      );
    },
  );

  testWidgets('working-only emit does not rebuild open-tab host', (
    tester,
  ) async {
    chatCubit.emit(
      chatCubit.state.copyWith(
        sessions: [
          _session(id: 'a', display: 'Alpha'),
          _session(id: 'b', display: 'Beta'),
        ],
      ),
    );
    workbenchCubit.openSession(_workspace.workspaceId, 'a');

    await pumpSidebar(tester);

    expect(
      find.byKey(const Key('workspace-sidebar-running-host-probe')),
      findsOneWidget,
    );

    final conversationProbe = _probeState(
      tester,
      WorkspaceSidebarKeys.conversationListProbe,
    );
    final runningProbe = _probeState(
      tester,
      WorkspaceSidebarKeys.runningHostProbe,
    );
    final conversationBuilds = conversationProbe.buildCount;
    final runningBuilds = runningProbe.buildCount;

    chatCubit.updateWorkingSessionsForTest({'a'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Open'), findsOneWidget);
    expect(
      conversationProbe.buildCount,
      conversationBuilds,
      reason: 'conversation list host must not rebuild on working-only',
    );
    expect(
      runningProbe.buildCount,
      runningBuilds,
      reason: 'open-tab host must not rebuild when membership is unchanged',
    );

    final alphaTile = find.byKey(const ValueKey('workspace-sidebar-session-a'));
    expect(alphaTile, findsOneWidget);
    expect(
      find.descendant(
        of: alphaTile,
        matching: find.byType(SessionWorkingSpinner),
      ),
      findsOneWidget,
    );

    final betaTile = find.byKey(const ValueKey('workspace-sidebar-session-b'));
    expect(
      find.descendant(
        of: betaTile,
        matching: find.byType(SessionWorkingSpinner),
      ),
      findsNothing,
    );
  });

  testWidgets('activating another center tab does not rebuild open-tab host', (
    tester,
  ) async {
    chatCubit.emit(
      chatCubit.state.copyWith(
        sessions: [_session(id: 'a', display: 'Alpha')],
      ),
    );
    workbenchCubit.openSession(_workspace.workspaceId, 'a');
    workbenchCubit.openFile(_workspace.workspaceId, '/tmp/readme.md');

    await pumpSidebar(tester);

    final runningProbe = _probeState(
      tester,
      WorkspaceSidebarKeys.runningHostProbe,
    );
    final runningBuilds = runningProbe.buildCount;

    workbenchCubit.openFile(
      _workspace.workspaceId,
      '/tmp/readme.md',
      activate: true,
    );
    await tester.pump();

    expect(
      runningProbe.buildCount,
      runningBuilds,
      reason: 'open-tab host must ignore non-session bar changes',
    );
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('open sessions strip is capped so history keeps a viewport', (
    tester,
  ) async {
    final ids = [for (var i = 0; i < 24; i++) 's$i'];
    chatCubit.emit(
      chatCubit.state.copyWith(
        sessions: [
          for (final id in ids) _session(id: id, display: id.toUpperCase()),
        ],
      ),
    );
    for (final id in ids) {
      workbenchCubit.openSession(_workspace.workspaceId, id);
    }

    await pumpSidebar(tester);

    final slot = tester.getSize(
      find.byKey(const ValueKey('workspace-sidebar-running-sessions-slot')),
    );
    expect(
      slot.height,
      lessThanOrEqualTo(360.0),
      reason: 'open sessions strip must not exceed its max height',
    );
    expect(
      slot.height,
      greaterThan(0.0),
      reason: 'the strip must still render when tabs are open',
    );
    expect(
      tester.getSize(find.byType(ReorderableListView)).height,
      greaterThan(0.0),
      reason: 'conversation history must keep a viewport below the strip',
    );

    // The section title must stay pinned while the rows scroll inside the cap.
    final titleFinder = find.text('Open');
    final slotRect = tester.getRect(
      find.byKey(const ValueKey('workspace-sidebar-running-sessions-slot')),
    );
    final titleTopBefore = tester.getTopLeft(titleFinder).dy;
    expect(titleTopBefore, greaterThanOrEqualTo(slotRect.top));

    await tester.drag(
      find.byKey(const ValueKey('workspace-running-sessions-scroll')),
      const Offset(0, -160),
    );
    await tester.pump();

    final titleRectAfter = tester.getRect(titleFinder);
    expect(
      titleRectAfter.top,
      closeTo(titleTopBefore, 0.01),
      reason: 'section title must not scroll with the open session rows',
    );
    expect(titleRectAfter.bottom, lessThanOrEqualTo(slotRect.bottom));
  });
}
