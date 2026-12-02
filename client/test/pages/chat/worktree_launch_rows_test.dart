import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/worktree_launch_status.dart';
import 'package:teampilot/pages/chat/worktree_launch_rows.dart';

Widget _host(Widget child) => MaterialApp(
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: appLocalizationsSupportedLocales,
  locale: const Locale('zh'),
  home: Scaffold(body: child),
);

void main() {
  testWidgets('creating row is collapsed and expands to the log', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const WorktreeLaunchRows(
          status: WorktreeLaunchStatus(
            phase: WorktreeLaunchPhase.creating,
            log: 'Preparing worktree',
          ),
        ),
      ),
    );
    expect(find.text('正在创建 worktree'), findsOneWidget);
    expect(find.text('Preparing worktree'), findsNothing);
    await tester.tap(find.text('正在创建 worktree'));
    await tester.pump();
    expect(find.text('Preparing worktree'), findsOneWidget);
    expect(find.text('正在启动任务'), findsNothing);
  });

  testWidgets('created row renames and never renders the starting row', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const WorktreeLaunchRows(
          status: WorktreeLaunchStatus(
            phase: WorktreeLaunchPhase.created,
            log: 'done',
          ),
        ),
      ),
    );
    expect(find.text('已创建 worktree'), findsOneWidget);
    expect(find.text('正在启动任务'), findsNothing);
  });

  testWidgets('failure keeps the creating title', (tester) async {
    await tester.pumpWidget(
      _host(
        const WorktreeLaunchRows(
          status: WorktreeLaunchStatus(
            phase: WorktreeLaunchPhase.failed,
            log: 'fatal: boom',
          ),
        ),
      ),
    );
    expect(find.text('正在创建 worktree'), findsOneWidget);
    expect(find.text('已创建 worktree'), findsNothing);
  });

  testWidgets('starting row is a live indicator without a chevron', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const WorktreeStartingRow()));
    expect(find.text('正在启动任务'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });
}
