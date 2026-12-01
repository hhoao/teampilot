import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/workspace_shell/workspace_shell.dart';
import 'package:teampilot/pages/workspace_shell/workspace_shell_tabs.dart';
import 'package:teampilot/widgets/workbench/workbench_group_lock_button.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

Widget _wrapShell(Widget shell) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: BlocProvider(
      create: (_) => LayoutCubit(),
      child: Scaffold(body: shell),
    ),
  );
}

void main() {
  testWidgets('workspace shell renders child without transition animation', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapShell(
        const WorkspaceShell(
          showHeader: false,
          breadcrumb: 'Team / Chat',
          title: 'Chat',
          subtitle: 'Terminal',
          actions: [],
          child: Text('Terminal body'),
        ),
      ),
    );

    expect(find.text('Terminal body'), findsOneWidget);
    expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
  });

  testWidgets('hides tab row when tabs empty and new-chat button off', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapShell(
        const WorkspaceShell(
          showHeader: false,
          breadcrumb: 'Team / Chat',
          title: 'Chat',
          subtitle: 'Terminal',
          actions: [],
          showNewChatButton: false,
          child: Text('Compose'),
        ),
      ),
    );

    expect(find.byType(WorkspaceShellTabRow), findsNothing);
    expect(find.byType(WorkspaceShellNewChatButton), findsNothing);
  });

  testWidgets('shows tab row when tabs empty but new-chat button on', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapShell(
        const WorkspaceShell(
          showHeader: false,
          breadcrumb: 'Team / Chat',
          title: 'Chat',
          subtitle: 'Terminal',
          actions: [],
          showNewChatButton: true,
          newChatTooltip: 'New',
          newConversationLabel: 'New Conversation',
          newTerminalLabel: 'New terminal',
          child: Text('Compose'),
        ),
      ),
    );

    expect(find.byType(WorkspaceShellTabRow), findsOneWidget);
    expect(find.byType(WorkspaceShellNewChatButton), findsOneWidget);
  });

  testWidgets('shows tab row and new-chat when tabs present', (tester) async {
    await tester.pumpWidget(
      _wrapShell(
        const WorkspaceShell(
          showHeader: false,
          breadcrumb: 'Team / Chat',
          title: 'Chat',
          subtitle: 'Terminal',
          actions: [],
          showNewChatButton: true,
          newChatTooltip: 'New',
          newConversationLabel: 'New Conversation',
          newTerminalLabel: 'New terminal',
          tabs: [TabInfo(id: 's1', title: 'Session')],
          child: Text('Session body'),
        ),
      ),
    );

    expect(find.byType(WorkspaceShellTabRow), findsOneWidget);
    expect(find.byType(WorkspaceShellNewChatButton), findsOneWidget);
    expect(find.text('Session'), findsOneWidget);
  });

  testWidgets('showTabBar false hides the strip and new-chat button', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapShell(
        const WorkspaceShell(
          showHeader: false,
          breadcrumb: 'Team / Chat',
          title: 'Chat',
          subtitle: 'Terminal',
          actions: [],
          showTabBar: false,
          showNewChatButton: true,
          newChatTooltip: 'New',
          newConversationLabel: 'New Conversation',
          newTerminalLabel: 'New terminal',
          tabs: [TabInfo(id: 's1', title: 'Session')],
          child: Text('Session body'),
        ),
      ),
    );

    expect(find.byType(WorkspaceShellTabRow), findsNothing);
    expect(find.byType(WorkspaceShellNewChatButton), findsNothing);
    expect(find.text('Session body'), findsOneWidget);
  });

  testWidgets('showTabBar defaults to true (strip renders)', (tester) async {
    await tester.pumpWidget(
      _wrapShell(
        const WorkspaceShell(
          showHeader: false,
          breadcrumb: 'Team / Chat',
          title: 'Chat',
          subtitle: 'Terminal',
          actions: [],
          showNewChatButton: true,
          newChatTooltip: 'New',
          newConversationLabel: 'New Conversation',
          newTerminalLabel: 'New terminal',
          tabs: [TabInfo(id: 's1', title: 'Session')],
          child: Text('Session body'),
        ),
      ),
    );

    expect(find.byType(WorkspaceShellTabRow), findsOneWidget);
    expect(find.byType(WorkspaceShellNewChatButton), findsOneWidget);
  });

  testWidgets('new-chat button sits after the last tab chip', (tester) async {
    await tester.pumpWidget(
      _wrapShell(
        const WorkspaceShell(
          showHeader: false,
          breadcrumb: 'Team / Chat',
          title: 'Chat',
          subtitle: 'Terminal',
          actions: [],
          showNewChatButton: true,
          newChatTooltip: 'New',
          newConversationLabel: 'New Conversation',
          newTerminalLabel: 'New terminal',
          tabs: [
            TabInfo(id: 's1', title: 'First'),
            TabInfo(id: 's2', title: 'Last'),
          ],
          child: Text('Session body'),
        ),
      ),
    );

    final lastTab = tester.getTopLeft(find.text('Last'));
    final newChat = tester.getTopLeft(find.byType(WorkspaceShellNewChatButton));
    expect(newChat.dx, greaterThan(lastTab.dx));
  });

  testWidgets('tab bar trailing control sits after new-chat control', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapShell(
        const WorkspaceShell(
          showHeader: false,
          breadcrumb: 'Team / Chat',
          title: 'Chat',
          subtitle: 'Terminal',
          actions: [],
          showNewChatButton: true,
          newChatTooltip: 'New',
          newConversationLabel: 'New Conversation',
          newTerminalLabel: 'New terminal',
          tabs: [TabInfo(id: 's1', title: 'Session')],
          tabBarTrailing: KeyedSubtree(
            key: ValueKey('tab-bar-trailing'),
            child: SizedBox(width: 24, height: 24),
          ),
          child: Text('Session body'),
        ),
      ),
    );

    final newChat = tester.getTopLeft(find.byType(WorkspaceShellNewChatButton));
    final trailing = tester.getTopLeft(
      find.byKey(const ValueKey('tab-bar-trailing')),
    );
    expect(trailing.dx, greaterThan(newChat.dx));
  });

  testWidgets('empty shell keeps a trailing group lock control available', (
    tester,
  ) async {
    var toggles = 0;
    await tester.pumpWidget(
      _wrapShell(
        WorkspaceShell(
          showHeader: false,
          breadcrumb: 'Team / Chat',
          title: 'Chat',
          subtitle: 'Terminal',
          actions: const [],
          tabBarTrailing: WorkbenchGroupLockButton(
            locked: true,
            onToggle: () => toggles++,
          ),
          child: const Text('Empty group body'),
        ),
      ),
    );

    expect(find.byType(WorkspaceShellTabRow), findsOneWidget);
    expect(find.byIcon(Icons.lock_outlined), findsOneWidget);
    await tester.tap(find.byType(WorkbenchGroupLockButton));
    expect(toggles, 1);
  });
}
