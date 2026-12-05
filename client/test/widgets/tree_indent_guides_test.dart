import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/widgets/tree_indent_guides.dart';

void main() {
  final layout = TreeIndentGuideLayout.fromRows(
    rows: const [
      (path: '/repo/a', depth: 0),
      (path: '/repo/a/lib', depth: 1),
      (path: '/repo/a/lib/src', depth: 2),
      (path: '/repo/a/lib/src/deep.dart', depth: 3),
      (path: '/repo/a/lib/src/last.dart', depth: 3),
      (path: '/repo/a/lib/other.dart', depth: 2),
      (path: '/repo/a/README.md', depth: 1),
      (path: '/repo/b', depth: 0),
      (path: '/repo/b/main.dart', depth: 1),
    ],
  );

  test('every visible ancestor level has a full guide line', () {
    expect(layout.ancestorLevelsFor(3), [0, 1, 2]);
    expect(layout.ancestorLevelsFor(2), [0, 1]);
    expect(layout.ancestorLevelsFor(1), [0]);
    expect(layout.ancestorLevelsFor(0), isEmpty);
  });

  test('only expanded folders add a branch connector', () {
    expect(layout.startsBranchAt(path: '/repo/a', depth: 0), isTrue);
    expect(layout.startsBranchAt(path: '/repo/a/lib', depth: 1), isTrue);
    expect(layout.startsBranchAt(path: '/repo/a/lib/src', depth: 2), isTrue);
    expect(
      layout.startsBranchAt(path: '/repo/a/lib/src/deep.dart', depth: 3),
      isFalse,
    );

    final collapsed = TreeIndentGuideLayout.fromRows(
      rows: const [
        (path: '/repo/a', depth: 0),
        (path: '/repo/a/lib', depth: 1),
        (path: '/repo/a/README.md', depth: 1),
        (path: '/repo/b', depth: 0),
      ],
    );
    expect(collapsed.startsBranchAt(path: '/repo/a', depth: 0), isTrue);
    expect(collapsed.startsBranchAt(path: '/repo/a/lib', depth: 1), isFalse);
  });

  test('single-root trees guide every level including empty placeholders', () {
    final singleRoot = TreeIndentGuideLayout.fromRows(
      rows: const [
        (path: '/repo/aempty', depth: 0),
        (path: '/repo/aempty', depth: 1),
        (path: '/repo/lib', depth: 0),
        (path: '/repo/lib/src', depth: 1),
        (path: '/repo/lib/src/main.dart', depth: 2),
        (path: '/repo/zeta', depth: 0),
      ],
    );
    expect(singleRoot.ancestorLevelsFor(1), [0]);
    expect(singleRoot.ancestorLevelsFor(2), [0, 1]);
    expect(singleRoot.startsBranchAt(path: '/repo/aempty', depth: 0), isTrue);
    expect(singleRoot.startsBranchAt(path: '/repo/aempty', depth: 1), isFalse);
    expect(singleRoot.startsBranchAt(path: '/repo/zeta', depth: 0), isFalse);
  });

  testWidgets('top-level leaf rows keep their child unwrapped', (tester) async {
    const child = SizedBox(key: ValueKey('child'));
    await tester.pumpWidget(
      MaterialApp(
        home: TreeIndentGuides(
          layout: layout,
          path: '/repo/leaf.dart',
          depth: 0,
          indentWidth: 16,
          lineOffset: 15,
          child: child,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('child')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TreeIndentGuides),
        matching: find.byType(CustomPaint),
      ),
      findsNothing,
    );
  });

  testWidgets('nested rows paint guides without intercepting pointers', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeIndentGuides(
          layout: layout,
          path: '/repo/a/lib/src/deep.dart',
          depth: 3,
          indentWidth: 16,
          lineOffset: 15,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.tapAt(const Offset(15, 20));
    expect(taps, 1);
    expect(
      find.descendant(
        of: find.byType(TreeIndentGuides),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('guides stay subtler than split dividers in $brightness', (
      tester,
    ) async {
      final colorScheme = ColorScheme.fromSeed(
        seedColor: Colors.blue,
        brightness: brightness,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: colorScheme),
          home: TreeIndentGuides(
            layout: layout,
            path: '/repo/a/lib',
            depth: 1,
            indentWidth: 16,
            lineOffset: 15,
            child: const SizedBox.expand(),
          ),
        ),
      );
      final customPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(TreeIndentGuides),
          matching: find.byType(CustomPaint),
        ),
      );
      final dynamic painter = customPaint.painter!;
      final guideColor = painter.color as Color;
      final dividerColor = colorScheme.outlineVariant.withValues(
        alpha: brightness == Brightness.dark ? 0.5 : 0.6,
      );
      expect(guideColor.a, greaterThan(0));
      expect(guideColor.a, lessThan(dividerColor.a));
    });
  }

  testWidgets('repaint updates guides without rebuilding the row', (
    tester,
  ) async {
    final offset = ValueNotifier<double>(0);
    addTearDown(offset.dispose);
    var childBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeIndentGuides(
          layout: layout,
          path: '/repo/a/lib/src/deep.dart',
          depth: 3,
          indentWidth: 16,
          lineOffset: 15,
          repaint: offset,
          offsetBuilder: () => offset.value,
          child: Builder(
            builder: (context) {
              childBuilds++;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    final customPaint = find.descendant(
      of: find.byType(TreeIndentGuides),
      matching: find.byType(CustomPaint),
    );
    final renderGuide = tester.renderObject<RenderCustomPaint>(customPaint);
    expect(childBuilds, 1);

    offset.value = 40;
    expect(childBuilds, 1);
    expect(renderGuide.debugNeedsPaint, isTrue);
    await tester.pump();
    expect(childBuilds, 1);
    expect(renderGuide.debugNeedsPaint, isFalse);
  });
}
