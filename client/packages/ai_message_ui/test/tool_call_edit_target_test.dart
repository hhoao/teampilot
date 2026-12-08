import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestFileResolver implements AiToolFileTargetResolver {
  const _TestFileResolver();

  @override
  AiToolFileTarget? resolve(AiToolCallPart part) {
    final path = part.args?['file_path'] as String? ??
        part.args?['path'] as String?;
    if (path == null) return null;
    final startLine = part.args?['start_line'] as int? ??
        part.args?['startLine'] as int? ??
        part.args?['offset'] as int?;
    final endLine = part.args?['end_line'] as int? ??
        part.args?['endLine'] as int?;
    final limit = part.args?['limit'] as int?;
    return AiToolFileTarget(
      path: path,
      startLine: startLine,
      endLine: endLine ??
          (startLine != null && limit != null
              ? startLine + limit - 1
              : null),
    );
  }
}

class _TestEditResolver implements AiEditToolTargetResolver {
  const _TestEditResolver();

  /// Mirrors the client's [StrReplaceEditHunkCodec] for the args shapes used
  /// here: builds a remove-line per old_string line and an add-line per
  /// new_string line (plus the pre-image line count for the badges).
  @override
  AiEditToolTarget? resolve(AiToolCallPart part) {
    final path = part.args?['file_path'] as String? ??
        part.args?['path'] as String?;
    if (path == null) return null;
    final oldString = part.args?['old_string'] as String?;
    final newString = part.args?['new_string'] as String?;
    if (oldString == null && newString == null) return null;
    final startLine = part.args?['start_line'] as int?;
    final oldLines = (oldString ?? '').split('\n');
    final newLines = (newString ?? '').split('\n');
    // Mirror the codec: gutter numbers advance across remove rows then add rows.
    var lineNumber = startLine;
    AiEditLine numbered(AiEditLineKind kind, String text) {
      final line = AiEditLine(kind: kind, text: text, lineNumber: lineNumber);
      if (lineNumber != null) {
        lineNumber = (lineNumber ?? 0) + 1;
      }
      return line;
    }

    final lines = <AiEditLine>[
      for (final text in oldLines) numbered(AiEditLineKind.remove, text),
      for (final text in newLines) numbered(AiEditLineKind.add, text),
    ];
    return AiEditToolTarget(
      hunk: AiEditHunk(
        path: path,
        lines: lines,
        addedCount: oldString == null ? 0 : newLines.length,
        removedCount: newString == null ? 0 : oldLines.length,
        startLine: startLine,
      ),
    );
  }
}

/// Returns two hunks for the `multi` tool call, one for any other call.
class _TwoFileEditResolver implements AiEditToolTargetResolver {
  const _TwoFileEditResolver();

  static const _a = AiEditHunk(
    path: '/w/a.dart',
    addedCount: 1,
    removedCount: 0,
    lines: [AiEditLine(kind: AiEditLineKind.add, text: 'alpha')],
  );
  static const _b = AiEditHunk(
    path: '/w/b.dart',
    addedCount: 2,
    removedCount: 0,
    lines: [
      AiEditLine(kind: AiEditLineKind.add, text: 'beta'),
      AiEditLine(kind: AiEditLineKind.add, text: 'gamma'),
    ],
  );

  @override
  AiEditToolTarget? resolve(AiToolCallPart part) {
    if (part.toolCallId != 'multi') return null;
    return const AiEditToolTarget(hunk: _a, hunks: [_a, _b]);
  }
}

class _TestShellResolver implements AiShellToolTargetResolver {
  const _TestShellResolver();

  @override
  AiShellToolTarget? resolve(AiToolCallPart part) {
    final cmd = part.args?['command'] as String? ??
        part.args?['cmd'] as String?;
    if (cmd == null) return null;
    return AiShellToolTarget(
      command: cmd,
      description: part.args?['description'] as String?,
    );
  }
}

Finder _editBodyFadeChevron() => find.descendant(
      of: find.byType(AiFadeExpandBody),
      matching: find.byKey(const ValueKey('ai-fade-expand-chevron')),
    );

Finder _visibleDiffText(String text) => find
    .descendant(
      of: find.byType(AiFadeExpandBody),
      matching: find.textContaining(text),
    )
    .hitTestable();

void main() {
  testWidgets('StrReplace shows header + badge; diff waits for expand', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'StrReplace',
                args: {
                  'file_path': 'lib/tp_sidebar_provider.dart',
                  'old_string': 'final double mobileBreakpoint;',
                  'new_string':
                      'final double mobileBreakpoint;\nfinal bool edgeOpenEnabled;',
                  'start_line': 40,
                },
                result: 'ok',
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('Used tool:'), findsNothing);
    expect(find.textContaining('Edit file'), findsOneWidget);
    expect(find.byIcon(Icons.code_outlined), findsNothing);
    expect(find.textContaining('tp_sidebar_provider.dart'), findsOneWidget);
    expect(find.textContaining('+'), findsWidgets);
    // Collapsed is header-only: the diff does not mount on its own.
    expect(find.textContaining('edgeOpenEnabled'), findsNothing);
    expect(find.byType(AiFadeExpandBody), findsNothing);
    expect(find.textContaining('ok'), findsNothing);

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    expect(find.textContaining('edgeOpenEnabled'), findsAtLeastNWidgets(1));
  });

  testWidgets('tap diff line does not toggle expand', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              initiallyExpanded: true,
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'StrReplace',
                args: {
                  'file_path': 'lib/a.dart',
                  'old_string': 'l1\nl2\nl3\nl4\nl5\nl6',
                  'new_string': 'l1\nl2\nl3\nl4\nl5\nlate-line',
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('late-line'), findsOneWidget);
    expect(find.byIcon(Icons.expand_less), findsWidgets);
    await tester.tap(_visibleDiffText('l3').first);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.expand_less), findsWidgets);
  });

  testWidgets('tap basename opens file and does not toggle expand', (
    tester,
  ) async {
    AiToolFileTarget? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
            onOpenFile: (t) async => opened = t,
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'StrReplace',
                args: {
                  'file_path': 'lib/a.dart',
                  'old_string': 'l1\nl2\nl3\nl4\nl5\nl6',
                  'new_string': 'l1\nl2\nl3\nl4\nl5\nlate-line',
                  'start_line': 1,
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('late-line'), findsNothing);
    expect(find.byIcon(Icons.expand_less), findsNothing);
    await tester.tap(find.textContaining('a.dart'));
    await tester.pumpAndSettle();
    expect(opened?.path, 'lib/a.dart');
    expect(find.byIcon(Icons.expand_less), findsNothing);
  });

  testWidgets('tap edit basename uses onOpenEditFile when wired', (
    tester,
  ) async {
    AiToolFileTarget? openedFile;
    AiToolFileTarget? openedEdit;
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
            onOpenFile: (t) async => openedFile = t,
            onOpenEditFile: (t) async => openedEdit = t,
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'StrReplace',
                args: {
                  'file_path': 'lib/a.dart',
                  'old_string': 'x',
                  'new_string': 'y',
                  'start_line': 10,
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('a.dart'));
    await tester.pumpAndSettle();
    expect(openedEdit?.path, 'lib/a.dart');
    expect(openedFile, isNull);
  });

  testWidgets('read card keeps using onOpenFile, not onOpenEditFile', (
    tester,
  ) async {
    AiToolFileTarget? openedFile;
    AiToolFileTarget? openedEdit;
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
            onOpenFile: (t) async => openedFile = t,
            onOpenEditFile: (t) async => openedEdit = t,
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'Read',
                args: {'file_path': 'lib/foo.dart'},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('foo.dart'));
    await tester.pumpAndSettle();
    expect(openedFile?.path, 'lib/foo.dart');
    expect(openedEdit, isNull);
  });

  testWidgets('gutter and +/- prefix are selection-disabled', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
          ),
          child: Scaffold(
            body: SelectionArea(
              child: AiToolCallPartView(
                initiallyExpanded: true,
                part: AiToolCallPart(
                  toolCallId: '1',
                  toolName: 'StrReplace',
                  args: {
                    'file_path': 'lib/a.dart',
                    'old_string': 'old',
                    'new_string': 'new',
                    'start_line': 10,
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.ancestor(of: find.text('10'), matching: find.byType(SelectionDeadZone)),
      findsWidgets,
    );
    expect(
      find.ancestor(
        of: find.descendant(
          of: find.byType(AiFadeExpandBody),
          matching: find.byWidgetPredicate(
            (w) => w is Text && (w.data == '+' || w.data == '-'),
          ),
        ),
        matching: find.byType(SelectionDeadZone),
      ),
      findsWidgets,
    );
    // Code body stays selectable.
    expect(
      find.ancestor(
        of: find.textContaining('new'),
        matching: find.byType(SelectionDeadZone),
      ),
      findsNothing,
    );
  });

  testWidgets('tap line gutter does not open file or toggle expand', (
    tester,
  ) async {
    AiToolFileTarget? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
            onOpenFile: (t) async => opened = t,
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              initiallyExpanded: true,
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'StrReplace',
                args: {
                  'file_path': 'lib/a.dart',
                  'old_string': 'l1\nl2\nl3\nl4\nl5\nl6',
                  'new_string': 'l1\nl2\nl3\nl4\nl5\nlate-line',
                  'start_line': 1,
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('late-line'), findsOneWidget);
    expect(find.byIcon(Icons.expand_less), findsWidgets);
    await tester.tap(
      find
          .descendant(
            of: find.byType(AiFadeExpandBody),
            matching: find.text('3'),
          )
          .hitTestable(),
    );
    await tester.pumpAndSettle();
    expect(opened, isNull);
    expect(find.byIcon(Icons.expand_less), findsWidgets);
  });

  testWidgets('expand grows same region; no Result: label or args JSON', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'StrReplace',
                args: {
                  'file_path': 'lib/a.dart',
                  'old_string': 'l1\nl2\nl3\nl4\nl5\nl6',
                  'new_string': 'l1\nl2\nl3\nl4\nl5\nlate-line',
                },
                result: 'ok',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('late-line'), findsNothing);
    expect(find.byIcon(Icons.expand_less), findsNothing);
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.expand_less), findsWidgets);
    expect(find.textContaining('late-line'), findsOneWidget);
    expect(find.textContaining('Result:'), findsNothing);
    expect(find.textContaining('old_string'), findsNothing);
  });

  testWidgets('body fade chevron collapses; header chevron reopens', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              initiallyExpanded: true,
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'StrReplace',
                args: {
                  'file_path': 'lib/a.dart',
                  'old_string': 'l1\nl2\nl3\nl4\nl5\nl6',
                  'new_string': 'l1\nl2\nl3\nl4\nl5\nlate-line',
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_editBodyFadeChevron(), findsOneWidget);
    expect(find.byIcon(Icons.expand_less), findsWidgets);
    expect(find.textContaining('late-line'), findsOneWidget);
    await tester.tap(_editBodyFadeChevron());
    await tester.pumpAndSettle();
    // Collapsed body unmounts; only the header chevron remains.
    expect(find.byIcon(Icons.expand_less), findsNothing);
    expect(find.textContaining('late-line'), findsNothing);
    expect(_editBodyFadeChevron(), findsNothing);
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.expand_less), findsWidgets);
    expect(find.textContaining('late-line'), findsOneWidget);
  });

  testWidgets('expanded long single-line add shows full text', (tester) async {
    const marker = 'UNIQUE_EXPAND_MARKER_TAIL';
    final longLine = '${'x' * 80}$marker';

    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
          ),
          child: Scaffold(
            body: AiToolCallPartView(
              initiallyExpanded: true,
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'StrReplace',
                args: {
                  'file_path': 'lib/a.dart',
                  'old_string': 'short',
                  'new_string': longLine,
                },
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.textContaining(marker), findsAtLeastNWidgets(1));
  });

  testWidgets('tap basename opens file with endLine', (tester) async {
    AiToolFileTarget? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
            onOpenFile: (t) async => opened = t,
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'StrReplace',
                args: {
                  'file_path': 'lib/a.dart',
                  'old_string': 'x',
                  'new_string': 'y',
                  'start_line': 10,
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.textContaining('a.dart'));
    await tester.pumpAndSettle();
    expect(opened?.path, 'lib/a.dart');
    expect(opened?.startLine, 10);
    expect(opened?.endLine, 11);
  });

  test('previewEditHunkLines prefers change window over leading context', () {
    final lines = [
      for (var i = 1; i <= 6; i++)
        AiEditLine(
          kind: AiEditLineKind.context,
          text: 'ctx$i',
          lineNumber: i,
        ),
      const AiEditLine(
        kind: AiEditLineKind.add,
        text: 'added-line',
        lineNumber: 7,
      ),
    ];
    final preview = previewEditHunkLines(lines, cap: 5);
    expect(preview.any((l) => l.text == 'added-line'), isTrue);
    expect(preview.any((l) => l.text == 'ctx1'), isFalse);
  });

  testWidgets('a multi-file edit shows every file section', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TwoFileEditResolver(),
            shellResolver: const _TestShellResolver(),
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              part: AiToolCallPart(
                toolCallId: 'multi',
                toolName: 'StrReplace',
                result: 'ok',
              ),
            ),
          ),
        ),
      ),
    );

    // Collapsed: header names both files and aggregates the counts.
    expect(find.textContaining('a.dart, b.dart'), findsOneWidget);
    expect(find.text('+3'), findsOneWidget);
    expect(find.textContaining('alpha'), findsNothing);

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();

    expect(find.textContaining('alpha'), findsAtLeastNWidgets(1));
    expect(find.textContaining('beta'), findsAtLeastNWidgets(1));
    expect(find.textContaining('gamma'), findsAtLeastNWidgets(1));
  });

  testWidgets('Read still uses summary chrome', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'Read',
                args: {'file_path': 'lib/foo.dart'},
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('Used tool:'), findsNothing);
    expect(find.textContaining('Read file'), findsOneWidget);
    expect(find.textContaining('foo.dart'), findsOneWidget);
    expect(find.byIcon(Icons.terminal), findsNothing);
  });

  testWidgets('Bash with command still uses shell chrome, not edit card', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiToolFileActionsScope(
          actions: AiToolFileActions(
            fileResolver: const _TestFileResolver(),
            editResolver: const _TestEditResolver(),
            shellResolver: const _TestShellResolver(),
          ),
          child: const Scaffold(
            body: AiToolCallPartView(
              part: AiToolCallPart(
                toolCallId: '1',
                toolName: 'Bash',
                args: {
                  'command': 'git status --short',
                  'description': 'Check worktree git state',
                },
                result: ' M client/lib/a.dart',
                status: AiToolCallStatus.complete,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('Used tool:'), findsNothing);
    expect(find.textContaining('Check worktree git state'), findsOneWidget);
    expect(find.textContaining('git status --short'), findsNothing);
    expect(find.textContaining('Result:'), findsNothing);
    expect(find.textContaining('Terminal command ran'), findsOneWidget);
    expect(find.byIcon(Icons.terminal), findsNothing);

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();

    expect(find.textContaining('\$'), findsWidgets);
    expect(find.textContaining('git status --short'), findsAtLeastNWidgets(1));
    expect(find.textContaining('M client/lib/a.dart'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Result:'), findsNothing);
    expect(find.textContaining('"command"'), findsNothing);
  });
}
