import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/services/diff/diff_model.dart';
import 'package:teampilot/widgets/diff/diff_git_actions.dart';
import 'package:teampilot/widgets/diff/diff_hunk_action_gutter.dart';

void main() {
  const block = DiffBlock(
    startRow: 0,
    endRow: 2,
    kind: DiffRowKind.modify,
  );
  final result = DiffResult(rows: const [], blocks: const [block]);

  Widget wrap(DiffGitActions actions) => MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: DiffHunkActionGutter(
        result: result,
        blocks: const [block],
        scrollOffset: 0,
        lineHeight: 20,
        topPadding: 0,
        actions: actions,
      ),
    ),
  );

  testWidgets('unstaged shows stage and revert per hunk', (tester) async {
    await tester.pumpWidget(
      wrap(
        DiffGitActions(
          onStageHunk: (_, _) async {},
          onRevertHunk: (_, _) async {},
        ),
      ),
    );
    expect(find.byKey(const Key('diff-stage-hunk-0')), findsOneWidget);
    expect(find.byKey(const Key('diff-revert-hunk-0')), findsOneWidget);
    expect(find.byKey(const Key('diff-unstage-hunk-0')), findsNothing);
  });

  testWidgets('staged shows unstage per hunk', (tester) async {
    await tester.pumpWidget(
      wrap(DiffGitActions(onUnstageHunk: (_, _) async {})),
    );
    expect(find.byKey(const Key('diff-unstage-hunk-0')), findsOneWidget);
    expect(find.byKey(const Key('diff-stage-hunk-0')), findsNothing);
  });

  testWidgets('callbacks use actionBlocks, layout uses blocks', (tester) async {
    DiffBlock? received;
    const layout = DiffBlock(
      startRow: 1,
      endRow: 5,
      kind: DiffRowKind.modify,
    );
    const action = DiffBlock(
      startRow: 1,
      endRow: 3,
      kind: DiffRowKind.modify,
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: DiffHunkActionGutter(
            result: result,
            blocks: const [layout],
            actionBlocks: const [action],
            scrollOffset: 0,
            lineHeight: 20,
            topPadding: 0,
            actions: DiffGitActions(
              onStageHunk: (_, block) async => received = block,
            ),
          ),
        ),
      ),
    );
    // Key follows the layout block's startRow.
    await tester.tap(find.byKey(const Key('diff-stage-hunk-1')));
    await tester.pump();
    expect(received, action);
    expect(received!.startRow, 1);
    expect(received!.endRow, 3);
  });

  testWidgets('busy gutter ignores taps', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      wrap(
        DiffGitActions(
          onStageHunk: (_, _) async => tapped = true,
          busy: true,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('diff-stage-hunk-0')));
    await tester.pump();
    expect(tapped, isFalse);
  });
}
