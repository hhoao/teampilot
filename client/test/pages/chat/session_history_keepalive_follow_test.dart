import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot/pages/chat/session_history_thread.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

List<AiMessage> _messages(int count) {
  return List.generate(
    count,
    (i) => AiMessage(
      id: 'm$i',
      role: AiRole.assistant,
      parts: [AiTextPart(text: 'msg $i')],
    ),
  );
}

/// Alternating roles: consecutive assistant messages coalesce into one turn,
/// so a same-role list would mount as a single giant turn body.
List<AiMessage> _turnMessages(int count) {
  return List.generate(
    count,
    (i) => AiMessage(
      id: 'm$i',
      role: i.isEven ? AiRole.user : AiRole.assistant,
      parts: [AiTextPart(text: 'msg $i')],
    ),
  );
}

/// Mirrors how the workbench stacks open sessions: every host stays mounted,
/// and the one that is not in front is wrapped in [TpKeepAliveLayer] +
/// `TickerMode(enabled: false)` (see `KeepAliveSessionStack`).
Widget _harness({
  required AiThreadRuntime runtime,
  required bool active,
  SessionHistoryLiveChrome liveChrome = SessionHistoryLiveChrome.none,
}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    locale: const Locale('en'),
    theme: ThemeData(extensions: [AiMessageTheme.test()]),
    home: Scaffold(
      body: SizedBox(
        width: 600,
        height: 400,
        child: TpKeepAliveLayer(
          active: active,
          child: TickerMode(
            enabled: active,
            child: SessionHistoryThread(
              runtime: runtime,
              hasOlder: false,
              isLoadingOlder: false,
              liveChrome: liveChrome,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Fixed-frame pump: the thread's stuck-to-end chain and the viewport's
/// chunked fill both run off post-frame callbacks, so `pumpAndSettle` can
/// stall (a bare chain does not schedule frames by itself).
///
/// The default covers both the open fill-arm window (500 ms) and the
/// background fill that follows it, one chunk per frame, so an assertion sees
/// the settled extent rather than a mid-fill estimate.
Future<void> _pumpFrames(WidgetTester tester, {int frames = 200}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

ScrollPosition _position(WidgetTester tester) {
  return tester.state<ScrollableState>(find.byType(Scrollable).first).position;
}

/// The topmost fully-visible message (the chunk straddling the viewport top has
/// a negative dy).
String _topVisibleMessageId(WidgetTester tester) {
  String? best;
  var bestDy = double.infinity;
  for (final element in find.byType(AiMessageView).evaluate()) {
    final view = element.widget as AiMessageView;
    final box = element.renderObject! as RenderBox;
    final dy = box.localToGlobal(Offset.zero).dy;
    if (dy >= 0 && dy < bestDy) {
      bestDy = dy;
      best = view.message.id;
    }
  }
  expect(best, isNotNull, reason: 'no message is visible in the viewport');
  return best!;
}

/// Vertical position of [messageId]'s top edge; the fixture renders each
/// message as a single chunk, so the id identifies one mounted view.
double _messageTop(WidgetTester tester, String messageId) {
  final element = find.byType(AiMessageView).evaluate().firstWhere(
    (e) => (e.widget as AiMessageView).message.id == messageId,
  );
  return (element.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
}

/// Messages currently mounted in the viewport, foreground or not.
int _mountedMessages(WidgetTester tester) =>
    find.byType(AiMessageView, skipOffstage: false).evaluate().length;

void main() {
  testWidgets('backgrounded thread re-sticks to the tip when the tab returns', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()..setMessages(_messages(40));
    await tester.pumpWidget(_harness(runtime: runtime, active: true));
    await _pumpFrames(tester);
    expect(
      _position(tester).pixels,
      closeTo(_position(tester).maxScrollExtent, 2),
    );

    // Leave the tab: the host stays mounted but is not foreground.
    await tester.pumpWidget(_harness(runtime: runtime, active: false));
    await _pumpFrames(tester);

    // The turn finished while away — no further runtime event will arrive
    // after the return, so the foreground handoff itself must re-anchor.
    runtime.setMessages(_messages(90));
    await _pumpFrames(tester);

    await tester.pumpWidget(_harness(runtime: runtime, active: true));
    await _pumpFrames(tester);

    final position = _position(tester);
    expect(
      position.pixels,
      closeTo(position.maxScrollExtent, 2),
      reason: 'returning to a followed thread must show the new tip',
    );
  });

  testWidgets('backgrounded live turn keeps following after the return', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()..setMessages(_messages(40));
    await tester.pumpWidget(
      _harness(
        runtime: runtime,
        active: true,
        liveChrome: SessionHistoryLiveChrome.running,
      ),
    );
    await _pumpFrames(tester);

    await tester.pumpWidget(
      _harness(
        runtime: runtime,
        active: false,
        liveChrome: SessionHistoryLiveChrome.running,
      ),
    );
    await _pumpFrames(tester);
    runtime.setMessages(_messages(90));
    await _pumpFrames(tester);

    await tester.pumpWidget(
      _harness(
        runtime: runtime,
        active: true,
        liveChrome: SessionHistoryLiveChrome.running,
      ),
    );
    await _pumpFrames(tester, frames: 5);

    expect(
      _position(tester).pixels,
      closeTo(_position(tester).maxScrollExtent, 2),
      reason: 'a live turn must re-attach to the tip on reactivation',
    );

    // Streaming continues: growth must keep being followed, not just the
    // one-time catch-up jump.
    runtime.setMessages(_messages(120));
    await _pumpFrames(tester, frames: 5);
    expect(
      _position(tester).pixels,
      closeTo(_position(tester).maxScrollExtent, 2),
    );
  });

  testWidgets('backgrounded thread scrolled up keeps its reading position', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()..setMessages(_messages(40));
    await tester.pumpWidget(_harness(runtime: runtime, active: true));
    await _pumpFrames(tester);

    // Read history: stick releases.
    _position(tester).jumpTo(1200);
    await _pumpFrames(tester, frames: 3);

    final anchorId = _topVisibleMessageId(tester);
    final anchorYBefore = _messageTop(tester, anchorId);

    await tester.pumpWidget(_harness(runtime: runtime, active: false));
    await _pumpFrames(tester);
    runtime.setMessages(_messages(90));
    await _pumpFrames(tester);

    await tester.pumpWidget(_harness(runtime: runtime, active: true));
    await _pumpFrames(tester);

    // The offset may shift while chunks above the viewport re-measure (the
    // correction keeps the anchor in place), so the reading position is
    // asserted on the anchor message, not on raw pixels.
    expect(
      _messageTop(tester, anchorId),
      closeTo(anchorYBefore, 2.0),
      reason: 'returning to a scrolled-up thread must not move the reading',
    );
    final position = _position(tester);
    expect(position.maxScrollExtent - position.pixels, greaterThan(2));
  });

  testWidgets('returning to an unchanged thread leaves the offset alone', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()..setMessages(_messages(40));
    await tester.pumpWidget(_harness(runtime: runtime, active: true));
    await _pumpFrames(tester);
    final before = _position(tester).pixels;

    await tester.pumpWidget(_harness(runtime: runtime, active: false));
    await _pumpFrames(tester);
    await tester.pumpWidget(_harness(runtime: runtime, active: true));
    await _pumpFrames(tester);

    expect(_position(tester).pixels, closeTo(before, 2));
  });

  testWidgets('a backgrounded thread does not grow its mounted window', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages(_turnMessages(40));
    await tester.pumpWidget(_harness(runtime: runtime, active: true));
    await _pumpFrames(tester);

    await tester.pumpWidget(_harness(runtime: runtime, active: false));
    await _pumpFrames(tester);
    final away = _mountedMessages(tester);

    runtime.setMessages(_turnMessages(200));
    await _pumpFrames(tester);

    expect(
      _mountedMessages(tester),
      lessThanOrEqualTo(away + 16),
      reason: 'a thread that is not in front cannot lay out or paint, so '
          'mounting more turns only accumulates work for the return frame '
          '(bounded by the retained window plus overscan on one edge)',
    );
  });

  testWidgets('returning to the tab resumes mounting on scroll', (
    tester,
  ) async {
    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages(_turnMessages(200));
    await tester.pumpWidget(_harness(runtime: runtime, active: true));
    await _pumpFrames(tester);

    // Read history mid-thread: at the tip the tail is fully mounted, so the
    // window has to sit above the tip for the return to have room to grow.
    _position(tester).jumpTo(600);
    await _pumpFrames(tester, frames: 5);

    await tester.pumpWidget(_harness(runtime: runtime, active: false));
    await _pumpFrames(tester);
    final away = _mountedMessages(tester);

    await tester.pumpWidget(_harness(runtime: runtime, active: true));
    await _pumpFrames(tester, frames: 5);

    // Slices mount as they enter the viewport, so the return is exercised with
    // a slow drag. A latched gate would leave the window at the away set.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(Scrollable).first),
    );
    for (var i = 0; i < 100; i++) {
      await gesture.moveBy(const Offset(0, 2));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await _pumpFrames(tester, frames: 10);

    final mounted = _mountedMessages(tester);
    expect(
      mounted,
      greaterThan(away),
      reason: 'the gate must only defer while offstage; scrolling after the '
          'return has to mount the slices that come into view',
    );
    expect(
      mounted,
      lessThan(away + 40),
      reason: 'residency stays bounded to the buffer around the viewport — '
          'the whole data window is no longer filled in the background',
    );
  });
}
