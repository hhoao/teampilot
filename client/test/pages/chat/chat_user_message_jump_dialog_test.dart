import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/chat_outline.dart';
import 'package:teampilot/pages/chat/chat_user_message_jump_dialog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

ChatOutlineEntry _entry(int i) => ChatOutlineEntry(
  id: 'm$i',
  messageIndex: i * 2,
  preview: 'user message $i',
);

Widget _host({
  required List<ChatOutlineEntry> entries,
  String? initialId,
  required void Function(ChatOutlineEntry?) onResult,
}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    locale: const Locale('en'),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            onResult(
              await showUserMessageJumpDialog(
                context: context,
                entries: entries,
                initialId: initialId,
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    ),
  );
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders entries and highlights the initial entry', (
    tester,
  ) async {
    final entries = [_entry(0), _entry(1), _entry(2)];
    await tester.pumpWidget(
      _host(entries: entries, initialId: 'm1', onResult: (_) {}),
    );
    await _open(tester);

    expect(find.text('User messages'), findsOneWidget);
    expect(find.text('user message 0'), findsOneWidget);
    expect(find.text('user message 1'), findsOneWidget);
    expect(find.text('user message 2'), findsOneWidget);

    final selected = tester.widget<TpHover>(
      find.byKey(const ValueKey('user-message-jump-item-m1')),
    );
    expect(selected.backgroundColor, isNotNull);

    final other = tester.widget<TpHover>(
      find.byKey(const ValueKey('user-message-jump-item-m0')),
    );
    expect(other.backgroundColor, isNull);
  });

  testWidgets('filter narrows the list and clearing restores it', (
    tester,
  ) async {
    final entries = [_entry(0), _entry(1), _entry(2)];
    await tester.pumpWidget(_host(entries: entries, onResult: (_) {}));
    await _open(tester);

    await tester.enterText(
      find.byKey(const Key('user-message-jump-filter')),
      'message 2',
    );
    await tester.pump();

    expect(find.text('user message 2'), findsOneWidget);
    expect(find.text('user message 0'), findsNothing);

    await tester.enterText(
      find.byKey(const Key('user-message-jump-filter')),
      '',
    );
    await tester.pump();

    expect(find.text('user message 0'), findsOneWidget);
  });

  testWidgets('Enter returns the first filtered entry', (tester) async {
    ChatOutlineEntry? result;
    final entries = [_entry(0), _entry(1), _entry(2)];
    await tester.pumpWidget(
      _host(entries: entries, onResult: (picked) => result = picked),
    );
    await _open(tester);

    await tester.enterText(
      find.byKey(const Key('user-message-jump-filter')),
      'message 2',
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(result?.id, 'm2');
  });

  testWidgets('tapping a row returns that entry', (tester) async {
    ChatOutlineEntry? result;
    final entries = [_entry(0), _entry(1)];
    await tester.pumpWidget(
      _host(entries: entries, onResult: (picked) => result = picked),
    );
    await _open(tester);

    await tester.tap(find.text('user message 1'));
    await tester.pumpAndSettle();

    expect(result?.id, 'm1');
  });

  testWidgets('empty entries show the empty label', (tester) async {
    await tester.pumpWidget(_host(entries: const [], onResult: (_) {}));
    await _open(tester);

    expect(find.text('No user messages yet'), findsOneWidget);
  });

  testWidgets('no filter match shows the no-match label', (tester) async {
    await tester.pumpWidget(_host(entries: [_entry(0)], onResult: (_) {}));
    await _open(tester);

    await tester.enterText(
      find.byKey(const Key('user-message-jump-filter')),
      'zzz',
    );
    await tester.pump();

    expect(find.text('No matching messages'), findsOneWidget);
  });

  testWidgets(
    'initial entry is scrolled near the top with two rows of context',
    (tester) async {
      // 30 rows keep the highlight's two-rows-of-context offset well inside the
      // scroll range and far enough from row 0 that the first row is not built.
      final entries = [for (var i = 0; i < 30; i++) _entry(i)];
      await tester.pumpWidget(
        _host(entries: entries, initialId: 'm20', onResult: (_) {}),
      );
      await _open(tester);

      final highlighted = find.byKey(
        const ValueKey('user-message-jump-item-m20'),
      );
      expect(highlighted, findsOneWidget);
      expect(
        find.byKey(const ValueKey('user-message-jump-item-m0')),
        findsNothing,
      );

      final listTop = tester.getTopLeft(find.byKey(kUserMessageJumpListKey)).dy;
      final rowTop = tester.getTopLeft(highlighted).dy;
      final gap = rowTop - listTop;
      final extent =
          tester
              .getTopLeft(
                find.byKey(const ValueKey('user-message-jump-item-m20')),
              )
              .dy -
          tester
              .getTopLeft(
                find.byKey(const ValueKey('user-message-jump-item-m19')),
              )
              .dy;
      expect(gap, greaterThanOrEqualTo(2 * extent - 8));
      expect(gap, lessThanOrEqualTo(2 * extent + 8));
    },
  );

  testWidgets('absent initial id starts at the bottom', (tester) async {
    // Enough rows to overflow the palette body so maxScrollExtent > 0.
    final entries = [for (var i = 0; i < 20; i++) _entry(i)];
    await tester.pumpWidget(_host(entries: entries, onResult: (_) {}));
    await _open(tester);

    expect(
      find.byKey(const ValueKey('user-message-jump-item-m19')),
      findsOneWidget,
    );
    final listRect = tester.getRect(find.byKey(kUserMessageJumpListKey));
    final lastRect = tester.getRect(
      find.byKey(const ValueKey('user-message-jump-item-m19')),
    );
    expect((listRect.bottom - lastRect.bottom).abs(), lessThanOrEqualTo(8));
  });

  testWidgets('filter is case-insensitive', (tester) async {
    final entries = [
      ChatOutlineEntry(id: 'm0', messageIndex: 0, preview: 'Fix The Alpha Bug'),
      ChatOutlineEntry(id: 'm1', messageIndex: 2, preview: 'beta'),
    ];
    await tester.pumpWidget(_host(entries: entries, onResult: (_) {}));
    await _open(tester);

    await tester.enterText(
      find.byKey(const Key('user-message-jump-filter')),
      'ALPHA',
    );
    await tester.pump();

    expect(find.text('Fix The Alpha Bug'), findsOneWidget);
    expect(find.text('beta'), findsNothing);
  });
}
