import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot/pages/chat/session_history_thread.dart';
import 'package:teampilot/services/chat/rewind/seat_branches.dart';

Widget _harness(
  AiThreadRuntime runtime, {
  ValueNotifier<String?>? visibleOwnerId,
  bool foreground = true,
}) {
  final app = MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    locale: const Locale('en'),
    theme: ThemeData(extensions: [AiMessageTheme.test()]),
    home: Scaffold(
      body: SizedBox(
        width: 600,
        height: 400,
        child: SessionHistoryThread(
          runtime: runtime,
          hasOlder: false,
          isLoadingOlder: false,
          liveChrome: SessionHistoryLiveChrome.none,
          visibleOwnerId: visibleOwnerId,
          branches: const SeatBranches.empty(),
        ),
      ),
    ),
  );
  return foreground ? app : TickerMode(enabled: false, child: app);
}

/// Assistant turn with enough parts to slice into several chunks.
AiMessage _bigAssistant(String id) => AiMessage(
  id: id,
  role: AiRole.assistant,
  parts: [for (var i = 0; i < 120; i++) AiTextPart(text: 't$i')],
);

List<AiMessage> _bigThread() => [
  const AiMessage(
    id: 'u0',
    role: AiRole.user,
    parts: [AiTextPart(text: 'hi')],
  ),
  _bigAssistant('a0'),
];

/// Two oversized turns, so the tail turn differs from the head turn.
List<AiMessage> _twoBigTurns() => [
  const AiMessage(
    id: 'u0',
    role: AiRole.user,
    parts: [AiTextPart(text: 'hi')],
  ),
  _bigAssistant('a0'),
  const AiMessage(
    id: 'u1',
    role: AiRole.user,
    parts: [AiTextPart(text: 'again')],
  ),
  _bigAssistant('a1'),
];

Future<void> _pumpOpen(WidgetTester tester) async {
  // Stay well under the 500 ms fill-arm window so the fill gate is still shut.
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _pumpFrames(WidgetTester tester, int frames) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

VirtualThreadViewport _viewport(WidgetTester tester) =>
    tester.widget<VirtualThreadViewport>(find.byType(VirtualThreadViewport));

void main() {
  testWidgets('oversized assistant message mounts as several chunks', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    await tester.pumpWidget(_harness(store));
    await _pumpOpen(tester);

    final viewport = _viewport(tester);
    expect(viewport.chunkMessageBuilder, isNotNull);
    expect(find.byType(AiMessageView).evaluate().length, lessThanOrEqualTo(4));
  });

  testWidgets('fill arms after the open idle window', (tester) async {
    final store = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    await tester.pumpWidget(_harness(store));
    await _pumpOpen(tester);

    var viewport = _viewport(tester);
    expect(viewport.allowFill, isFalse);

    await tester.pump(const Duration(milliseconds: 600));
    viewport = _viewport(tester);
    expect(viewport.allowFill, isTrue);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(AiMessageView).evaluate().length, greaterThan(4));
  });

  testWidgets('user scroll arms fill before the idle window', (tester) async {
    final store = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    await tester.pumpWidget(_harness(store));
    await _pumpOpen(tester);

    expect(_viewport(tester).allowFill, isFalse);

    await tester.dragFrom(const Offset(300, 100), const Offset(0, 60));
    await tester.pump();

    expect(_viewport(tester).allowFill, isTrue);
  });

  testWidgets('background host keeps fill gated', (tester) async {
    final store = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    await tester.pumpWidget(_harness(store, foreground: false));
    await _pumpOpen(tester);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    expect(_viewport(tester).allowFill, isFalse);
  });

  testWidgets('each mounted slice is keyed and carries its part range', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    await tester.pumpWidget(_harness(store));
    await _pumpOpen(tester);
    await tester.pump(const Duration(milliseconds: 600));
    await _pumpFrames(tester, 30);

    final views = tester
        .widgetList<AiMessageView>(find.byType(AiMessageView))
        .where((view) => view.message.id == 'a0')
        .toList();
    expect(views.length, greaterThan(1));
    final keys = views.map((view) => view.key).toSet();
    expect(keys.length, views.length);
    for (final view in views) {
      expect(view.partRange, isNotNull);
    }
    // The slices tile the message without gaps or overlaps.
    final ranges = views.map((view) => view.partRange!).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    expect(ranges.first.start, 0);
    expect(ranges.last.end, 120);
    for (var i = 1; i < ranges.length; i++) {
      expect(ranges[i].start, ranges[i - 1].end);
    }
  });

  testWidgets('open at end publishes the tail turn owner', (tester) async {
    final owner = ValueNotifier<String?>(null);
    addTearDown(owner.dispose);
    final store = ExternalStoreAiThreadRuntime()..setMessages(_twoBigTurns());
    await tester.pumpWidget(_harness(store, visibleOwnerId: owner));
    await _pumpOpen(tester);

    expect(owner.value, 'u1');

    await tester.pump(const Duration(milliseconds: 600));
    await _pumpFrames(tester, 30);
    expect(owner.value, 'u1');
  });
}
