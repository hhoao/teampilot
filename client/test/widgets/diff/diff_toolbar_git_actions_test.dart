import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/widgets/diff/diff_git_actions.dart';
import 'package:teampilot/widgets/diff/diff_toolbar.dart';
import 'package:teampilot/widgets/diff/diff_view_controller.dart';

void main() {
  Widget harness(DiffGitActions actions) => MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: DiffToolbar(
        controller: DiffViewController(),
        mode: DiffViewMode.unified,
        onModeChanged: (_) {},
        ignoreWhitespace: false,
        onIgnoreWhitespaceChanged: (_) {},
        showIgnoreWhitespace: false,
        fullContext: false,
        onFullContextChanged: (_) {},
        showFullContext: false,
        foldUnchanged: false,
        onFoldUnchangedChanged: (_) {},
        showFoldUnchanged: false,
        gitActions: actions,
      ),
    ),
  );

  testWidgets('unstaged actions show discard and stage, not unstage', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        DiffGitActions(
          onStageFile: () async {},
          onDiscardFile: () async {},
        ),
      ),
    );
    expect(find.byKey(const Key('diff-stage-file')), findsOneWidget);
    expect(find.byKey(const Key('diff-discard-file')), findsOneWidget);
    expect(find.byKey(const Key('diff-unstage-file')), findsNothing);
  });

  testWidgets('staged actions show unstage only', (tester) async {
    await tester.pumpWidget(
      harness(DiffGitActions(onUnstageFile: () async {})),
    );
    expect(find.byKey(const Key('diff-unstage-file')), findsOneWidget);
    expect(find.byKey(const Key('diff-stage-file')), findsNothing);
    expect(find.byKey(const Key('diff-discard-file')), findsNothing);
  });

  testWidgets('busy actions replace buttons with a spinner', (tester) async {
    await tester.pumpWidget(
      harness(
        DiffGitActions(onStageFile: () async {}, busy: true),
      ),
    );
    expect(find.byKey(const Key('diff-git-busy')), findsOneWidget);
    expect(find.byKey(const Key('diff-stage-file')), findsNothing);
  });
}
