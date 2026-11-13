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
  String? scrollAnchorKey,
  Map<String, double>? scrollAnchors,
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
          scrollAnchorKey: scrollAnchorKey,
          scrollAnchors: scrollAnchors,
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

/// Many short turns: the gated fill mounts several of them above the viewport
/// while the user drags, and each is much shorter than its estimate.
List<AiMessage> _manyShortTurns() => [
  for (var i = 0; i < 40; i++)
    AiMessage(
      id: 'm$i',
      role: AiRole.user,
      parts: [AiTextPart(text: 'msg $i')],
    ),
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

ScrollPosition _position(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable).first).position;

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

  testWidgets('runtime swap re-shuts the open fill gate', (tester) async {
    final first = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    final second = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    await tester.pumpWidget(_harness(first));
    await _pumpOpen(tester);

    // Arm the gate on the open idle window, then swap the runtime the way a
    // member/seat switch (or an edit rollback) does.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(_viewport(tester).allowFill, isTrue);

    await tester.pumpWidget(_harness(second));
    await tester.pump();
    // The swap is a re-open: the swapped-in transcript must not fill on the
    // first frame even though the gate was open for the previous runtime.
    expect(_viewport(tester).allowFill, isFalse);

    // ...and it opens again once the idle window has elapsed.
    await tester.pump(const Duration(milliseconds: 600));
    expect(_viewport(tester).allowFill, isTrue);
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

  testWidgets('anchor restore keeps the open fill gate shut and still lands', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()..setMessages(_bigThread());
    final anchors = <String, double>{'s1': 2000};
    await tester.pumpWidget(
      _harness(store, scrollAnchorKey: 's1', scrollAnchors: anchors),
    );
    await _pumpOpen(tester);

    // Reopening a session with a stored anchor is gated like a cold open: the
    // restore lands in estimate space, but nothing fills before the idle
    // window (or a user scroll).
    expect(_viewport(tester).allowFill, isFalse);
    expect(_position(tester).pixels, 2000);

    await tester.pump(const Duration(milliseconds: 600));
    expect(_viewport(tester).allowFill, isTrue);
    await _pumpFrames(tester, 40);

    // The resumed restore regime covers the fill measuring the chunks above
    // the anchor, so the offset is not dragged off it.
    expect(_position(tester).pixels, 2000);
  });

  testWidgets('fill measuring above the viewport does not abort a drag', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_manyShortTurns());
    await tester.pumpWidget(_harness(store));
    await _pumpOpen(tester);

    final position = _position(tester);
    expect(position.maxScrollExtent, greaterThan(0));

    // This drag is what opens the fill gate; while the finger is down the fill
    // mounts and measures the turns above the viewport — measured heights are
    // much shorter than their estimates, so every one of them asks the host
    // for a scroll correction.
    final gesture = await tester.startGesture(const Offset(300, 100));
    await tester.pump();
    // Drag down: the finger scrolls back into history. The first move is
    // consumed by drag recognition, the second is the scroll itself.
    await gesture.moveBy(const Offset(0, 80));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 80));
    await tester.pump();
    final top = position.pixels;
    final maxAtDrag = position.maxScrollExtent;
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      // A correction applied mid-gesture would `jumpTo` → `goIdle()` and
      // dispose the drag.
      expect(position.isScrollingNotifier.value, isTrue);
    }

    // The fill really measured turns above the viewport — each one asks for a
    // correction...
    expect(position.maxScrollExtent, lessThan(maxAtDrag));
    // ...and the drag is still alive. With an unconditional correction the
    // first one calls `jumpTo` → `goIdle()` and disposes the gesture.
    expect(position.isScrollingNotifier.value, isTrue);
    // The offset only moved because the layout clamped it to the shrinking
    // extent; it never jumped back towards the tip.
    final leftAt = position.pixels;
    expect(leftAt, lessThanOrEqualTo(top + 0.5));
    expect(leftAt, greaterThan(0));

    // Hold the finger down until the fill has measured every turn above the
    // viewport: nothing is measured after the release, so only the retried
    // correction can move the offset then.
    await _pumpFrames(tester, 60);
    expect(position.isScrollingNotifier.value, isTrue);
    final heldEnd = position.maxScrollExtent;
    expect(heldEnd, lessThan(maxAtDrag));

    await gesture.up();
    await tester.pump();
    await _pumpFrames(tester, 4);

    // Ending the gesture retries the deferred correction instead of dropping
    // it: the offset converges once, back onto the reading gap the drag opened
    // (the layout had clamped it away), and never jumps past it.
    expect(position.maxScrollExtent, heldEnd);
    final settled = position.pixels;
    expect(settled, lessThanOrEqualTo(leftAt + 0.5));
    expect(settled, greaterThanOrEqualTo(leftAt - (maxAtDrag - heldEnd) - 0.5));
    expect(heldEnd - settled, closeTo(80, 2));
  });
}
