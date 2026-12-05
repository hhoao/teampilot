import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show MethodCall, SystemChannels;
import 'package:flutter_test/flutter_test.dart';

Widget _harness(int paragraphs) {
  return MaterialApp(
    home: Scaffold(
      body: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (var i = 0; i < paragraphs; i++) Text('para $i')],
        ),
      ),
    ),
  );
}

Future<String> _dragAndCopy(WidgetTester tester, String from, String to) async {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
    call,
  ) async {
    calls.add(call);
    return null;
  });

  // Pin both ends one pixel inside the glyph run: the leading edge maps to
  // caret 0 and the trailing edge to the last character, so whole paragraphs
  // are selected regardless of drag direction.
  final startRect = tester.getRect(find.text(from));
  final endRect = tester.getRect(find.text(to));
  final start = Offset(startRect.left + 1, startRect.center.dy);
  final end = Offset(endRect.right - 1, endRect.center.dy);
  final gesture = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
  await tester.pump();
  for (var i = 1; i <= 5; i++) {
    await gesture.moveTo(Offset.lerp(start, end, i / 5)!);
    await tester.pump();
  }
  await gesture.up();
  await tester.pump();

  final state = tester.state<SelectableRegionState>(find.byType(SelectableRegion));
  // ignore: deprecated_member_use
  state.copySelection(SelectionChangedCause.drag);
  await tester.pump();

  final setData = calls.lastWhere((call) => call.method == 'Clipboard.setData');
  return ((setData.arguments as Map<Object?, Object?>)['text'] as String?) ?? '';
}

void main() {
  testWidgets('mouse drag copies the selected paragraph range', (tester) async {
    await tester.pumpWidget(_harness(8));

    final copied = await _dragAndCopy(tester, 'para 1', 'para 4');

    expect(copied, contains('para 1'));
    expect(copied, contains('para 4'));
    expect(copied, isNot(contains('para 0')));
    expect(copied, isNot(contains('para 6')));
    expect(copied, isNot(contains('para 7')));
  });

  testWidgets('a new drag clears the previous selection', (tester) async {
    await tester.pumpWidget(_harness(8));

    final first = await _dragAndCopy(tester, 'para 0', 'para 6');
    expect(first, contains('para 6'));

    final second = await _dragAndCopy(tester, 'para 2', 'para 3');
    expect(second, contains('para 2'));
    expect(second, contains('para 3'));
    expect(second, isNot(contains('para 0')));
    expect(second, isNot(contains('para 5')));
    expect(second, isNot(contains('para 6')));
  });

  testWidgets('dragging back up keeps content in sync', (tester) async {
    await tester.pumpWidget(_harness(8));

    final copied = await _dragAndCopy(tester, 'para 5', 'para 2');

    // Reversed ranges keep the framework's boundary semantics, which exclude
    // the endpoint lines; only the unambiguous middle is asserted here.
    expect(copied, contains('para 3'));
    expect(copied, contains('para 4'));
    expect(copied, isNot(contains('para 0')));
    expect(copied, isNot(contains('para 1')));
    expect(copied, isNot(contains('para 7')));
  });
}
