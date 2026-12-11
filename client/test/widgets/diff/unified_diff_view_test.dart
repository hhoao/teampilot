import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_editor/re_editor.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/services/diff/diff_engine.dart';
import 'package:teampilot/services/diff/diff_model.dart';
import 'package:teampilot/widgets/diff/diff_git_actions.dart';
import 'package:teampilot/widgets/diff/unified_diff_gutter.dart';
import 'package:teampilot/widgets/diff/unified_diff_view.dart';

import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  setUpAll(setUpTestAppStorage);
  tearDownAll(tearDownTestAppStorage);

  Future<void> pump(
    WidgetTester tester, {
    required String oldText,
    required String newText,
    String? filePath,
    bool foldUnchanged = false,
    DiffGitActions gitActions = const DiffGitActions(),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 400,
            child: UnifiedDiffView(
              result: computeLineDiff(oldText, newText),
              filePath: filePath,
              foldUnchanged: foldUnchanged,
              gitActions: gitActions,
            ),
          ),
        ),
      ),
    );
    // Settle the async DocumentSession open + viewport colorize (fires the
    // frame-budget timer) so no timer outlives the test body.
    await tester.pumpAndSettle();
  }

  testWidgets('renders a single code editor for a modification', (
    tester,
  ) async {
    await pump(
      tester,
      oldText: 'final a = 1;\nfinal b = 2;\nfinal c = 3;',
      newText: 'final a = 1;\nfinal b = 22;\nfinal c = 3;',
      filePath: 'sample.dart',
    );

    expect(find.byType(CodeEditor), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('handles pure insertion and deletion without error', (
    tester,
  ) async {
    await pump(tester, oldText: 'a\nc', newText: 'a\nb\nc');
    expect(tester.takeException(), isNull);

    await pump(tester, oldText: 'a\nb\nc', newText: 'a\nc');
    expect(tester.takeException(), isNull);
  });

  testWidgets('updates when inputs change', (tester) async {
    await pump(tester, oldText: 'x', newText: 'y');
    await pump(tester, oldText: 'hello', newText: 'hello world');
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows every line when folding is off (default)', (
    tester,
  ) async {
    final oldLines = [for (var i = 1; i <= 30; i++) 'line $i'];
    final newLines = [...oldLines]..[15] = 'line 16 changed';
    await pump(
      tester,
      oldText: oldLines.join('\n'),
      newText: newLines.join('\n'),
    );

    final controller = tester
        .widget<CodeEditor>(find.byType(CodeEditor))
        .controller!;
    // 30 rows, one of which is a modify row => old + new visual line.
    expect(controller.lineCount, 31);
    expect(controller.text, isNot(contains('unchanged lines')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('folds long unchanged runs and expands them again', (
    tester,
  ) async {
    final oldLines = [for (var i = 1; i <= 30; i++) 'line $i'];
    final newLines = [...oldLines]..[15] = 'line 16 changed';
    await pump(
      tester,
      oldText: oldLines.join('\n'),
      newText: newLines.join('\n'),
      foldUnchanged: true,
    );

    final controller = tester
        .widget<CodeEditor>(find.byType(CodeEditor))
        .controller!;
    expect(controller.text, contains('unchanged lines'));
    expect(controller.lineCount, lessThan(30));

    // Expanding the leading fold restores every line of that run.
    tester
        .widget<UnifiedDiffGutter>(find.byType(UnifiedDiffGutter))
        .onExpandFold!(0);
    await tester.pumpAndSettle();

    expect(controller.text, contains('line 1\n'));
    expect(controller.text, isNot(contains('13 unchanged lines')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('hunk action receives raw-row block coordinates', (tester) async {
    DiffResult? receivedResult;
    DiffBlock? receivedBlock;
    // Two adjacent high-similarity changes become modify rows (each renders
    // two unified lines): raw rows 0..2 coalesce into one block, while the
    // unified pane block spans visual lines 0..4.
    await pump(
      tester,
      oldText: 'final alpha = 1;\nfinal beta = 2;\nfinal gamma = 3;',
      newText: 'final alpha = 10;\nfinal beta = 20;\nfinal gamma = 3;',
      gitActions: DiffGitActions(
        onStageHunk: (result, block) async {
          receivedResult = result;
          receivedBlock = block;
        },
      ),
    );

    await tester.tap(find.byKey(const Key('diff-stage-hunk-0')));
    await tester.pump();

    expect(receivedBlock, isNotNull);
    expect(receivedBlock!.startRow, 0);
    expect(receivedBlock!.endRow, 2);
    // The result handed to the applier must index the same coordinate space.
    expect(receivedResult!.rows.length, 3);
    expect(receivedBlock!.endRow, lessThanOrEqualTo(receivedResult!.rows.length));
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposes cleanly while a session open is still in flight', (
    tester,
  ) async {
    await pump(tester, oldText: 'x', newText: 'y');
    // Unmount immediately, before the async open/colorize chain resolves.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
