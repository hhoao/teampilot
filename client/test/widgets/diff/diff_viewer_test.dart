import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_editor/re_editor.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/widgets/diff/diff_toolbar.dart';
import 'package:teampilot/widgets/diff/diff_viewer.dart';
import 'package:teampilot/widgets/diff/side_by_side_diff_view.dart';
import 'package:teampilot/widgets/diff/unified_diff_view.dart';

import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  setUpAll(setUpTestAppStorage);
  tearDownAll(tearDownTestAppStorage);

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 400,
            child: DiffViewer.fromTexts(
              oldText: 'final a = 1;\nfinal b = 2;',
              newText: 'final a = 1;\nfinal b = 22;\nfinal c = 3;',
              filePath: 'sample.dart',
            ),
          ),
        ),
      ),
    );
    // Settle the async DocumentSession open + viewport colorize (fires the
    // frame-budget timer) so no timer outlives the test body.
    await tester.pumpAndSettle();
  }

  testWidgets('renders toolbar over a unified body by default', (tester) async {
    await pump(tester);
    expect(find.byType(DiffToolbar), findsOneWidget);
    expect(find.byType(UnifiedDiffView), findsOneWidget);
    expect(find.byType(SideBySideDiffView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switches to side-by-side layout', (tester) async {
    await pump(tester);
    await tester.tap(find.byIcon(Icons.view_column_outlined));
    await tester.pumpAndSettle();
    expect(find.byType(SideBySideDiffView), findsOneWidget);
    expect(find.byType(UnifiedDiffView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('toggling ignore whitespace does not throw', (tester) async {
    await pump(tester);
    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    await tester.tap(find.byTooltip(l10n.diff.ignoreWhitespace));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('fold-unchanged is off by default and toggles from the toolbar', (
    tester,
  ) async {
    final oldLines = [for (var i = 1; i <= 30; i++) 'line $i'];
    final newLines = [...oldLines]..[15] = 'line 16 changed';
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 400,
            child: DiffViewer.fromTexts(
              oldText: oldLines.join('\n'),
              newText: newLines.join('\n'),
              filePath: 'sample.dart',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    CodeLineEditingController controller() =>
        tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!;

    // Off by default: every line renders, no placeholder.
    expect(controller().lineCount, 31);
    expect(controller().text, isNot(contains('unchanged lines')));

    await tester.tap(find.byTooltip(l10n.diff.foldUnchanged));
    await tester.pumpAndSettle();
    expect(controller().text, contains('unchanged lines'));
    expect(controller().lineCount, lessThan(31));

    // Toggling it back restores the full file.
    await tester.tap(find.byTooltip(l10n.diff.foldUnchanged));
    await tester.pumpAndSettle();
    expect(controller().lineCount, 31);
    expect(tester.takeException(), isNull);
  });

  testWidgets('next-change navigation does not throw', (tester) async {
    await pump(tester);
    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    await tester.tap(find.byTooltip(l10n.diff.nextChange));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'fromUnifiedDiff renders and hides ignore-ws without a reloader',
    (tester) async {
      const diff = '''
--- a/f.dart
+++ b/f.dart
@@ -1,2 +1,2 @@
 final a = 1;
-final b = 2;
+final b = 22;
''';
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 400,
              child: DiffViewer.fromUnifiedDiff(
                diffText: diff,
                filePath: 'f.dart',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final l10n = await const AppLocalizationsCompatDelegate().load(
        const Locale('en'),
      );
      expect(find.byType(UnifiedDiffView), findsOneWidget);
      // No reloader => ignore-whitespace toggle is hidden.
      expect(find.byTooltip(l10n.diff.ignoreWhitespace), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('show-all is off by default and expands on the first click', (
    tester,
  ) async {
    const limited = '''
--- a/f.dart
+++ b/f.dart
@@ -2,2 +2,2 @@
 line2
-line3
+line3-changed
''';
    const expanded = '''
--- a/f.dart
+++ b/f.dart
@@ -1,4 +1,4 @@
 line1
 line2
-line3
+line3-changed
 line4
''';
    final calls = <bool>[];
    Future<String?> reload(bool ignoreWhitespace, bool fullContext) async {
      calls.add(fullContext);
      return fullContext ? expanded : limited;
    }

    Future<void> pumpViewer(String diffText) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 400,
              child: DiffViewer.fromUnifiedDiff(
                // Stable per tab, like the workbench surface.
                key: const ValueKey('tab'),
                diffText: diffText,
                filePath: 'f.dart',
                reloadDiff: reload,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pumpViewer(limited);
    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    CodeLineEditingController controller() =>
        tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!;

    // Off by default: no reload on mount, only the hunk is rendered.
    expect(calls, isEmpty);
    expect(controller().text, isNot(contains('line1')));

    // One click is enough to expand.
    await tester.tap(find.byTooltip(l10n.diff.showAllLines));
    await tester.pumpAndSettle();
    expect(calls, [true]);
    expect(controller().text, contains('line1'));

    // A parent rebuild with the reloaded text (same key) must not reset the
    // toggle: the next click turns it off instead of expanding again.
    await pumpViewer(expanded);
    expect(controller().text, contains('line1'));
    await tester.tap(find.byTooltip(l10n.diff.showAllLines));
    await tester.pumpAndSettle();
    expect(calls, [true, false]);
    expect(controller().text, isNot(contains('line1')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a writable diff hides show-all and bands both panes', (
    tester,
  ) async {
    const diff = '''
--- a/f.dart
+++ b/f.dart
@@ -1,3 +1,3 @@
 a
-b
+x
 c
''';
    Future<void> pumpViewer({bool isDirty = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 400,
              child: DiffViewer.fromUnifiedDiff(
                key: const ValueKey('tab'),
                diffText: diff,
                filePath: 'f.dart',
                reloadDiff: (ignoreWhitespace, fullContext) async => diff,
                initialMode: DiffViewMode.sideBySide,
                initialFullContext: true,
                writable: true,
                canonicalText: 'a\nx\nc',
                onCanonicalChanged: (_) {},
                isDirty: isDirty,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final l10n = await const AppLocalizationsCompatDelegate().load(
      const Locale('en'),
    );
    List<CodeEditor> panes() =>
        tester.widgetList<CodeEditor>(find.byType(CodeEditor)).toList();

    await pumpViewer();
    // The editable pane always holds the whole file, so the context toggle
    // would desync it; it is hidden instead.
    expect(find.byTooltip(l10n.diff.showAllLines), findsNothing);
    expect(panes(), hasLength(2));
    expect(panes().first.lineDecorations, isNotEmpty);
    expect(panes().last.lineDecorations, isNotEmpty);

    // Once the buffer drifts from the diff it was computed from, the bands no
    // longer line up and are dropped.
    await pumpViewer(isDirty: true);
    expect(panes().last.lineDecorations, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'fromUnifiedDiff remounts when key changes for a different file',
    (tester) async {
      const first = '''
--- a/a.dart
+++ b/a.dart
@@ -1 +1 @@
-old-a
+new-a
''';
      const second = '''
--- a/b.dart
+++ b/b.dart
@@ -1 +1 @@
-old-b
+new-b
''';
      Future<void> pumpDiff(String diff, String path) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: appLocalizationsSupportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 400,
                child: DiffViewer.fromUnifiedDiff(
                  key: ValueKey(path),
                  diffText: diff,
                  filePath: path,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpDiff(first, 'a.dart');
      expect(find.byType(DiffViewer), findsOneWidget);
      expect(
        tester.widget<DiffViewer>(find.byType(DiffViewer)).filePath,
        'a.dart',
      );

      await pumpDiff(second, 'b.dart');
      expect(
        tester.widget<DiffViewer>(find.byType(DiffViewer)).filePath,
        'b.dart',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'fromUnifiedDiff does not reload on mount when caller already provided text',
    (tester) async {
      const initial = '''
--- a/f.dart
+++ b/f.dart
@@ -1,3 +1,3 @@
 line1
-line2
+line2-changed
 line3
''';
      const expanded = '''
--- a/f.dart
+++ b/f.dart
@@ -1,4 +1,4 @@
 line0
 line1
-line2
+line2-changed
 line3
''';
      var reloadCalls = 0;
      Future<String?> reload(bool ignoreWhitespace, bool fullContext) async {
        reloadCalls++;
        return fullContext ? expanded : initial;
      }

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 400,
              child: DiffViewer.fromUnifiedDiff(
                diffText: expanded,
                filePath: 'f.dart',
                reloadDiff: reload,
                initialFullContext: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(reloadCalls, 0);

      final l10n = await const AppLocalizationsCompatDelegate().load(
        const Locale('en'),
      );
      await tester.tap(find.byTooltip(l10n.diff.showAllLines));
      await tester.pumpAndSettle();
      expect(reloadCalls, 1);

      await tester.tap(find.byTooltip(l10n.diff.showAllLines));
      await tester.pumpAndSettle();
      expect(reloadCalls, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('secondary tap exposes copy and select all', (tester) async {
    DiffTextActions? captured;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 400,
            child: DiffViewer.fromTexts(
              oldText: 'final a = 1;',
              newText: 'final a = 2;',
              filePath: 'sample.dart',
              onSecondaryTapDown: (details, actions) => captured = actions,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(CodeEditor)),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.up();
    await tester.pump();

    expect(captured, isNotNull);
    captured!.selectAll();
    await tester.pump();

    final controller = tester
        .widget<CodeEditor>(find.byType(CodeEditor))
        .controller!;
    expect(controller.selectedText, controller.text);
    expect(controller.selectedText, isNotEmpty);
  });
}
