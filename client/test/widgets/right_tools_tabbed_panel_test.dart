import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/workspace_tools_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/widgets/right_tools/tabbed_panel.dart';
import 'package:teampilot/widgets/right_tools/tool_view.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

Widget _wrap(
  Widget child, {
  required WorkspaceToolsCubit toolsCubit,
  double scale = 1.0,
}) {
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF2563EB));
  return TpTheme(
    data: TpThemeData.fromColorScheme(scheme, scale: scale),
    child: MaterialApp(
      theme: ThemeData(colorScheme: scheme, useMaterial3: true),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: BlocProvider.value(value: toolsCubit, child: child),
      ),
    ),
  );
}

void main() {
  testWidgets('empty open set shows the open-tab picker', (tester) async {
    final toolsCubit = WorkspaceToolsCubit();
    addTearDown(toolsCubit.close);
    await tester.pumpWidget(
      _wrap(
        const TabbedPanel(
          views: [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
            ToolView(
              id: 'mailbox',
              icon: Icons.mail_outline,
              label: 'Mailbox',
              child: Text('mailbox-body'),
            ),
          ],
        ),
        toolsCubit: toolsCubit,
      ),
    );

    expect(find.text('Open a tab'), findsOneWidget);
    expect(find.text('members-body'), findsNothing);
    expect(find.byIcon(Icons.add), findsNothing);
  });

  testWidgets('picker tiles and tab chips use click cursor on hover', (
    tester,
  ) async {
    final toolsCubit = WorkspaceToolsCubit()
      ..ensureOpenAndSelect('ws-1', 'members');
    addTearDown(toolsCubit.close);
    await tester.pumpWidget(
      _wrap(
        TabbedPanel(
          scopeId: 'ws-1',
          views: const [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
            ToolView(
              id: 'mailbox',
              icon: Icons.mail_outline,
              label: 'Mailbox',
              child: Text('mailbox-body'),
            ),
          ],
        ),
        toolsCubit: toolsCubit,
      ),
    );

    final tabTpHover = find.ancestor(
      of: find.byIcon(Icons.groups_outlined),
      matching: find.byType(TpHover),
    );
    final tabHover = tester.widget<MouseRegion>(
      find.descendant(of: tabTpHover, matching: find.byType(MouseRegion)).first,
    );
    expect(tabHover.cursor, SystemMouseCursors.click);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();

    final pickerTpHover = find.ancestor(
      of: find.text('Mailbox').last,
      matching: find.byType(TpHover),
    );
    final pickerHover = tester.widget<MouseRegion>(
      find
          .descendant(of: pickerTpHover, matching: find.byType(MouseRegion))
          .first,
    );
    expect(pickerHover.cursor, SystemMouseCursors.click);
  });

  testWidgets('open tab strip shows the label next to the icon', (
    tester,
  ) async {
    final toolsCubit = WorkspaceToolsCubit()
      ..ensureOpenAndSelect('ws-1', 'members');
    addTearDown(toolsCubit.close);
    await tester.pumpWidget(
      _wrap(
        TabbedPanel(
          scopeId: 'ws-1',
          views: const [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
          ],
        ),
        toolsCubit: toolsCubit,
      ),
    );

    expect(find.text('Members'), findsOneWidget);
    final tooltip = tester.widget<Tooltip>(
      find.ancestor(
        of: find.byIcon(Icons.groups_outlined),
        matching: find.byType(Tooltip),
      ),
    );
    expect(tooltip.message, 'Members');
  });

  testWidgets('hovering a tab swaps its icon for the close control', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final toolsCubit = WorkspaceToolsCubit()
      ..ensureOpenAndSelect('ws-1', 'members');
    addTearDown(toolsCubit.close);
    await tester.pumpWidget(
      _wrap(
        TabbedPanel(
          scopeId: 'ws-1',
          views: const [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
          ],
        ),
        toolsCubit: toolsCubit,
      ),
    );

    expect(find.byIcon(Icons.groups_outlined), findsOneWidget);
    expect(find.byIcon(Icons.close), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Members')));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.groups_outlined), findsNothing);
    expect(find.byIcon(Icons.close), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('active tab uses a pill background', (
    tester,
  ) async {
    final toolsCubit = WorkspaceToolsCubit()
      ..ensureOpenAndSelect('ws-1', 'members');
    addTearDown(toolsCubit.close);
    await tester.pumpWidget(
      _wrap(
        TabbedPanel(
          scopeId: 'ws-1',
          views: const [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
          ],
        ),
        toolsCubit: toolsCubit,
      ),
    );

    final chip = tester.widget<TpHover>(
      find
          .ancestor(
            of: find.text('Members'),
            matching: find.byType(TpHover),
          )
          .first,
    );
    expect(chip.height, 32);
    expect(chip.borderRadius, BorderRadius.circular(8));
    expect(chip.backgroundColor, isNotNull);
  });

  testWidgets('zoomed tab icon is laid out at its token size', (tester) async {
    final toolsCubit = WorkspaceToolsCubit()
      ..ensureOpenAndSelect('ws-1', 'members');
    addTearDown(toolsCubit.close);
    await tester.pumpWidget(
      _wrap(
        TabbedPanel(
          scopeId: 'ws-1',
          views: const [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
          ],
        ),
        toolsCubit: toolsCubit,
        scale: 1.3,
      ),
    );

    final icon = find.byIcon(Icons.groups_outlined);
    final tokenSize = tester.element(icon).tpIconSizes.md;
    // A cramped icon box clips the glyph and pushes its ink off centre.
    expect(tokenSize, greaterThan(20));
    expect(tester.getSize(icon), Size(tokenSize, tokenSize));
  });

  testWidgets('open tab title uses xl text style', (tester) async {
    final toolsCubit = WorkspaceToolsCubit();
    addTearDown(toolsCubit.close);
    await tester.pumpWidget(
      _wrap(
        const TabbedPanel(
          views: [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
          ],
        ),
        toolsCubit: toolsCubit,
      ),
    );

    final title = tester.widget<Text>(find.text('Open a tab'));
    final styles = TpTextStyles.of(tester.element(find.text('Open a tab')));
    expect(title.style?.fontSize, styles.xl.fontSize);
  });

  testWidgets('opening a picker tile mounts and keeps the body', (
    tester,
  ) async {
    final toolsCubit = WorkspaceToolsCubit();
    addTearDown(toolsCubit.close);
    await tester.pumpWidget(
      _wrap(
        TabbedPanel(
          scopeId: 'ws-1',
          views: const [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
            ToolView(
              id: 'mailbox',
              icon: Icons.mail_outline,
              label: 'Mailbox',
              child: Text('mailbox-body'),
              badgeCount: 3,
            ),
          ],
        ),
        toolsCubit: toolsCubit,
      ),
    );

    await tester.tap(find.text('Mailbox'));
    await tester.pump();
    expect(find.text('mailbox-body'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(toolsCubit.openIdsFor('ws-1'), ['mailbox']);
  });

  testWidgets('persisted open tab shows on first frame', (tester) async {
    final toolsCubit = WorkspaceToolsCubit()
      ..ensureOpenAndSelect('ws-1', 'mailbox');
    addTearDown(toolsCubit.close);

    await tester.pumpWidget(
      _wrap(
        TabbedPanel(
          scopeId: 'ws-1',
          views: const [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
            ToolView(
              id: 'mailbox',
              icon: Icons.mail_outline,
              label: 'Mailbox',
              child: Text('mailbox-body'),
            ),
          ],
        ),
        toolsCubit: toolsCubit,
      ),
    );

    expect(find.text('mailbox-body'), findsOneWidget);
  });

  testWidgets('closing the last tab returns to the picker', (tester) async {
    final toolsCubit = WorkspaceToolsCubit()
      ..ensureOpenAndSelect('ws-1', 'members');
    addTearDown(toolsCubit.close);

    await tester.pumpWidget(
      _wrap(
        TabbedPanel(
          scopeId: 'ws-1',
          views: const [
            ToolView(
              id: 'members',
              icon: Icons.groups_outlined,
              label: 'Members',
              child: Text('members-body'),
            ),
            ToolView(
              id: 'mailbox',
              icon: Icons.mail_outline,
              label: 'Mailbox',
              child: Text('mailbox-body'),
            ),
          ],
        ),
        toolsCubit: toolsCubit,
      ),
    );

    expect(find.text('members-body'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(find.text('Open a tab'), findsOneWidget);
    expect(find.text('members-body'), findsNothing);
  });

  testWidgets('catalog shrink keeps remembered ids for the next catalog', (
    tester,
  ) async {
    final toolsCubit = WorkspaceToolsCubit()
      ..ensureOpenAndSelect('ws-1', 'members')
      ..ensureOpenAndSelect('ws-1', 'fileTree');
    addTearDown(toolsCubit.close);

    Widget panel(List<ToolView> views) => _wrap(
      TabbedPanel(scopeId: 'ws-1', views: views),
      toolsCubit: toolsCubit,
    );

    const membersAndTree = [
      ToolView(
        id: 'members',
        icon: Icons.groups_outlined,
        label: 'Members',
        child: Text('members-body'),
      ),
      ToolView(
        id: 'fileTree',
        icon: Icons.folder_outlined,
        label: 'Files',
        child: Text('tree-body'),
      ),
    ];
    const treeOnly = [
      ToolView(
        id: 'fileTree',
        icon: Icons.folder_outlined,
        label: 'Files',
        child: Text('tree-body'),
      ),
    ];

    await tester.pumpWidget(panel(membersAndTree));
    expect(find.text('members-body'), findsOneWidget);

    await tester.pumpWidget(panel(treeOnly));
    await tester.pump();
    expect(find.text('members-body'), findsNothing);
    expect(toolsCubit.openIdsFor('ws-1'), ['members', 'fileTree']);

    await tester.pumpWidget(panel(membersAndTree));
    await tester.pump();
    expect(find.text('members-body'), findsOneWidget);
  });
}
