import 'dart:async';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/chat/history_scroll_cursor_lock.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot/pages/chat/session_history_scroll_to_bottom_button.dart';
import 'package:teampilot/pages/chat/session_history_thread.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:teampilot/services/chat/rewind/seat_branches.dart';
import 'package:teampilot/widgets/scroll_cursor_lock.dart';
import 'package:teampilot/widgets/session_working_spinner.dart';
import 'package:tp_markdown/tp_markdown.dart'
    show ContentDisplayMode, MarkdownDisplayModeScope;

import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

List<AiMessage> _soloUserMessages(int count) {
  return List.generate(
    count,
    (i) => AiMessage(
      id: 'm$i',
      role: AiRole.user,
      parts: [AiTextPart(text: 'msg $i')],
    ),
  );
}

Widget _harness({
  required AiThreadRuntime runtime,
  bool hasOlder = false,
  bool isLoadingOlder = false,
  SessionHistoryLiveChrome liveChrome = SessionHistoryLiveChrome.none,
  String? backgroundLabel,
  String? provisioningLabel,
  Future<void> Function()? onLoadOlder,
  ValueNotifier<String?>? visibleOwnerId,
  bool? mobilePerformanceMode,
  bool expandLatest = true,
  double width = 600,
  double height = 400,
  SeatBranches? branches,
  VoidCallback? onFindRequested,
  VoidCallback? onJumpToUserRequested,
  SendState sends = const SendState(),
  Future<bool> Function(
    String messageId,
    String text, {
    required bool reopenEditor,
  })?
  onEditUserMessage,
  DateTime Function()? clock,
}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    locale: const Locale('en'),
    theme: ThemeData(
      extensions: [AiMessageTheme.test(cotExpandLatestOnOpen: expandLatest)],
    ),
    home: Scaffold(
      body: SizedBox(
        width: width,
        height: height,
        child: SessionHistoryThread(
          runtime: runtime,
          hasOlder: hasOlder,
          isLoadingOlder: isLoadingOlder,
          liveChrome: liveChrome,
          backgroundLabel: backgroundLabel,
          provisioningLabel: provisioningLabel,
          onLoadOlder: onLoadOlder,
          visibleOwnerId: visibleOwnerId,
          mobilePerformanceMode: mobilePerformanceMode,
          branches: branches ?? const SeatBranches.empty(),
          onFindRequested: onFindRequested,
          onJumpToUserRequested: onJumpToUserRequested,
          sends: sends,
          onEditUserMessage: onEditUserMessage,
          clock: clock,
        ),
      ),
    ),
  );
}

/// Pump a thread whose live chrome renders an endless spinner, so
/// `pumpUntilSettled` would never complete.
Future<void> _pumpLive(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

SendTransaction _sendTx({
  required String text,
  required SendOrigin origin,
  SendPhase phase = SendPhase.accepted,
}) => SendTransaction(
  id: 'tx-${origin.name}',
  intent: SendIntent(
    workspaceId: 'ws',
    sessionId: 's',
    memberId: 'm',
    text: text,
    origin: origin,
  ),
  channel: SendChannelKind.pty,
  phase: phase,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  testWidgets('an edit resend paints no tail bubble', (tester) async {
    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages(const [
        AiMessage(
          id: 'u0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'original')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        runtime: runtime,
        sends: SendState(
          transactions: [
            _sendTx(text: 'edited text', origin: SendOrigin.edit),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(find.text('edited text'), findsNothing);

    // The same row from a normal send still paints its bubble.
    await tester.pumpWidget(
      _harness(
        runtime: runtime,
        sends: SendState(
          transactions: [
            _sendTx(text: 'edited text', origin: SendOrigin.history),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(find.text('edited text'), findsOneWidget);
  });

  testWidgets(
    'SessionHistoryThread builds SelectionArea and VirtualThreadViewport',
    (tester) async {
      final store = ExternalStoreAiThreadRuntime()
        ..setMessages(_soloUserMessages(5));

      await tester.pumpWidget(_harness(runtime: store));
      await pumpUntilSettled(tester);

      expect(find.byType(SelectionArea), findsOneWidget);
      expect(find.byType(Scrollable), findsWidgets);
      expect(find.byType(VirtualThreadViewport), findsOneWidget);
    },
  );

  testWidgets('mobile history does not fill the loaded data window', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(40));

    await tester.pumpWidget(
      _harness(runtime: store, mobilePerformanceMode: true),
    );
    await pumpUntilSettled(tester);

    final viewport = tester.widget<VirtualThreadViewport>(
      find.byType(VirtualThreadViewport),
    );
    expect(viewport.fillDataWindow, isFalse);
    expect(viewport.retainMountedTurns, isFalse);
  });

  testWidgets('desktop history keeps the existing residency policy', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(40));

    await tester.pumpWidget(
      _harness(runtime: store, mobilePerformanceMode: false),
    );
    await pumpUntilSettled(tester);

    final viewport = tester.widget<VirtualThreadViewport>(
      find.byType(VirtualThreadViewport),
    );
    expect(viewport.fillDataWindow, isTrue);
    expect(viewport.retainMountedTurns, isTrue);
  });

  testWidgets('live tip thinking process auto-expands even with tool calls', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages([
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: const [
            AiReasoningPart(text: 'old thinking'),
            AiToolCallPart(toolCallId: 'c1', toolName: 'Read'),
          ],
        ),
        AiMessage(
          id: 'a2',
          role: AiRole.assistant,
          parts: const [
            AiReasoningPart(text: 'tip thinking'),
            AiToolCallPart(toolCallId: 'c2', toolName: 'Read'),
          ],
        ),
      ]);

    await tester.pumpWidget(
      _harness(runtime: store, liveChrome: SessionHistoryLiveChrome.running),
    );
    await _pumpLive(tester);

    // Live tip chain still auto-expands (it is mounted open even with a
    // tool-call tail), but the tool-call tail folds every reasoning body.
    // A visible folded 'Thought' row proves the chain is open; exactly one
    // such row also proves the older message (a1) stays collapsed.
    expect(find.textContaining('tip thinking'), findsNothing);
    expect(find.text('Thought'), findsOneWidget);
    expect(find.textContaining('old thinking'), findsNothing);
  });

  testWidgets('tip thinking process folds once the turn ends', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages([
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: const [
            AiReasoningPart(text: 'tip thinking'),
            AiToolCallPart(toolCallId: 'c1', toolName: 'Read'),
          ],
        ),
      ]);

    await tester.pumpWidget(
      _harness(runtime: store, liveChrome: SessionHistoryLiveChrome.running),
    );
    await _pumpLive(tester);
    // Live: chain open, reasoning body folded to its 'Reasoning' row.
    expect(find.textContaining('tip thinking'), findsNothing);
    expect(find.text('Thought'), findsOneWidget);

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    // Turn end: whole chain collapses to the 'Thinking process' header.
    expect(find.textContaining('Thinking process'), findsOneWidget);
    expect(find.textContaining('tip thinking'), findsNothing);
    expect(find.text('Thought'), findsNothing);
  });

  testWidgets('tip thinking process folds when answer prose starts', (
    tester,
  ) async {
    List<AiMessage> messages(String tail) => [
      AiMessage(
        id: 'a1',
        role: AiRole.assistant,
        parts: [
          const AiReasoningPart(text: 'tip thinking'),
          const AiToolCallPart(toolCallId: 'c1', toolName: 'Read'),
          if (tail.isNotEmpty) AiTextPart(text: tail),
        ],
      ),
    ];
    final store = ExternalStoreAiThreadRuntime()..setMessages(messages(''));

    await tester.pumpWidget(
      _harness(runtime: store, liveChrome: SessionHistoryLiveChrome.running),
    );
    await _pumpLive(tester);
    // Live: chain open, reasoning body folded to its 'Reasoning' row.
    expect(find.textContaining('tip thinking'), findsNothing);
    expect(find.text('Thought'), findsOneWidget);

    store.setMessages(messages('final answer'));
    await _pumpLive(tester);

    // Prose start: chain collapses; prose rendered outside the chain.
    expect(find.text('final answer'), findsOneWidget);
    expect(find.textContaining('tip thinking'), findsNothing);
    expect(find.text('Thought'), findsNothing);
  });

  testWidgets('tip thinking process stays collapsed when the pref is off', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages([
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: const [
            AiReasoningPart(text: 'tip thinking'),
            AiToolCallPart(toolCallId: 'c1', toolName: 'Read'),
          ],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        runtime: store,
        liveChrome: SessionHistoryLiveChrome.running,
        expandLatest: false,
      ),
    );
    await _pumpLive(tester);

    expect(find.textContaining('Thinking process'), findsOneWidget);
    expect(find.textContaining('tip thinking'), findsNothing);
  });

  // SelectionArea must sit *inside* the scroll content. As a scroll
  // ancestor, Scrollable's _ScrollableSelectionContainerDelegate re-dispatches
  // synthesized edge events from stale fragment geometry whenever the
  // virtualized viewport mounts/unmounts turns, re-arming the edge auto
  // scroller: a plain trackpad click on text then scrolls the thread upward
  // uncontrollably, and selection highlights land above the pointer
  // (flutter/flutter#110917 workaround).
  testWidgets('SelectionArea nests inside SingleChildScrollView content', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(5));

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    final scrollView = find.byType(SingleChildScrollView);
    expect(scrollView, findsOneWidget);
    expect(
      find.descendant(of: scrollView, matching: find.byType(SelectionArea)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: scrollView, matching: find.byType(SelectionArea)),
      findsNothing,
    );
  });

  testWidgets('drag-selecting beyond the top edge does not scroll the thread', (
    tester,
  ) async {
    // SelectionArea is nested inside the scroll content, so there is no
    // selection edge auto-scroll at all: dragging beyond the viewport top
    // while selecting must leave the scroll position (and pagination) alone.
    // With SelectionArea as a scroll ancestor, the framework's auto scroller
    // plus the virtualized viewport's mount churn re-armed each other and a
    // plain click could crawl the thread upward forever.
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(120));
    var loadCalls = 0;

    await tester.pumpWidget(
      _harness(
        runtime: store,
        hasOlder: true,
        onLoadOlder: () async {
          loadCalls++;
        },
      ),
    );
    await pumpUntilSettled(tester, timeout: const Duration(seconds: 30));
    // Opening gates the background fill behind a short idle window: let it
    // arm and finish, so the baseline offset below is the settled extent (as
    // before the gate) rather than a pre-measurement estimate.
    await tester.pump(const Duration(milliseconds: 600));
    await pumpUntilSettled(tester, timeout: const Duration(seconds: 30));

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final before = position.pixels;
    expect(before, greaterThan(100));

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(SingleChildScrollView)) +
          const Offset(0, -80),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    // Hold the drag beyond the top edge of the viewport.
    await gesture.moveTo(const Offset(200, -60));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await pumpUntilSettled(tester);

    expect(position.pixels, closeTo(before, 2.0));
    expect(loadCalls, 0, reason: 'selection drag must not trigger load-older');
  });

  testWidgets('keeps scroll position when loading older history', (
    tester,
  ) async {
    final recent = _soloUserMessages(40);
    final older = List.generate(
      20,
      (i) => AiMessage(
        id: 'old$i',
        role: AiRole.user,
        parts: [AiTextPart(text: 'old msg $i')],
      ),
    );
    final store = ExternalStoreAiThreadRuntime()..setMessages(recent);
    final loadGate = Completer<void>();
    var loadStarted = false;

    Future<void> onLoadOlder() async {
      loadStarted = true;
      await loadGate.future;
      store.setMessages([...older, ...recent]);
    }

    await tester.pumpWidget(
      _harness(runtime: store, hasOlder: true, onLoadOlder: onLoadOlder),
    );
    await pumpUntilSettled(tester);

    final scrollable = find.byType(Scrollable).first;
    for (var i = 0; i < 50; i++) {
      await tester.drag(scrollable, const Offset(0, 400));
      await tester.pump();
    }
    await pumpUntilSettled(tester);

    for (var i = 0; i < 40 && !loadStarted; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(loadStarted, isTrue, reason: 'scroll near top must trigger load');

    final anchorFinder = find.text('msg 0');
    expect(anchorFinder, findsOneWidget);
    final anchorYBefore = tester.getTopLeft(anchorFinder).dy;

    loadGate.complete();
    await pumpUntilSettled(tester, timeout: const Duration(seconds: 30));

    final anchorYAfter = tester.getTopLeft(anchorFinder).dy;
    expect(
      anchorYAfter,
      closeTo(anchorYBefore, 2.0),
      reason: 'prepend must not jump the anchor message on screen',
    );
    // Prepended turns above the viewport stay unmounted until the reader
    // scrolls up to them (no background fill at rest).
    expect(find.text('old msg 0'), findsNothing);
    for (var i = 0; i < 30; i++) {
      await tester.drag(scrollable, const Offset(0, 400));
      await tester.pump();
    }
    await pumpUntilSettled(tester);
    expect(find.text('old msg 0'), findsOneWidget);
  });

  testWidgets('load older page failure leaves current messages mounted', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(40));
    var loadStarted = false;

    Future<void> onLoadOlder() async {
      loadStarted = true;
      // Seat records a soft error and does not prepend.
    }

    await tester.pumpWidget(
      _harness(runtime: store, hasOlder: true, onLoadOlder: onLoadOlder),
    );
    await pumpUntilSettled(tester);

    final scrollable = find.byType(Scrollable).first;
    for (var i = 0; i < 50; i++) {
      await tester.drag(scrollable, const Offset(0, 400));
      await tester.pump();
    }
    await pumpUntilSettled(tester);

    for (var i = 0; i < 40 && !loadStarted; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(loadStarted, isTrue);
    await pumpUntilSettled(tester);

    // Bounded window: at the top only the visible slices are mounted, so the
    // anchor stays and the failed load neither clears nor remounts the data.
    expect(find.text('msg 0'), findsOneWidget);
    expect(store.messages.length, 40);

    // The tail is legitimately unmounted away from the viewport; scrolling back
    // to it must still find it, proving the failure dropped nothing.
    for (var i = 0; i < 50; i++) {
      await tester.drag(scrollable, const Offset(0, -400));
      await tester.pump();
    }
    await pumpUntilSettled(tester);
    expect(find.text('msg 39'), findsOneWidget);
  });

  testWidgets(
    'SessionHistoryThread with hasOlder exposes viewport header and load-older',
    (tester) async {
      var loadOlderCalls = 0;
      final store = ExternalStoreAiThreadRuntime()
        ..setMessages(_soloUserMessages(40));

      await tester.pumpWidget(
        _harness(
          runtime: store,
          hasOlder: true,
          onLoadOlder: () async => loadOlderCalls++,
        ),
      );
      await pumpUntilSettled(tester);

      expect(find.byType(VirtualThreadViewport), findsOneWidget);

      // Break stick-to-end, then drag toward the top until load-older fires.
      final scrollable = find.byType(Scrollable).first;
      await tester.drag(scrollable, const Offset(0, 80));
      await pumpUntilSettled(tester);

      for (var i = 0; i < 40 && loadOlderCalls == 0; i++) {
        await tester.drag(scrollable, const Offset(0, 400));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }
      await pumpUntilSettled(tester);

      expect(loadOlderCalls, greaterThan(0));
    },
  );

  testWidgets(
    'scroll-up rebuilds viewport with suppressMeasureScrollCorrection false',
    (tester) async {
      final store = ExternalStoreAiThreadRuntime()
        ..setMessages(_soloUserMessages(20));

      await tester.pumpWidget(_harness(runtime: store));
      await pumpUntilSettled(tester);

      final before = tester.widget<VirtualThreadViewport>(
        find.byType(VirtualThreadViewport),
      );
      expect(before.suppressMeasureScrollCorrection, isTrue);
      expect(before.retainMountedTurns, isTrue);
      expect(before.fillDataWindow, isTrue);

      await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
      await pumpUntilSettled(tester);

      final after = tester.widget<VirtualThreadViewport>(
        find.byType(VirtualThreadViewport),
      );
      expect(after.suppressMeasureScrollCorrection, isFalse);
    },
  );

  testWidgets('jump button appears when scrolled up and badges new messages', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(20));

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    expect(find.byKey(kSessionHistoryScrollToBottomButtonKey), findsNothing);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await pumpUntilSettled(tester);

    expect(find.byKey(kSessionHistoryScrollToBottomButtonKey), findsOneWidget);
    expect(find.byKey(kSessionHistoryNewMessagesDotKey), findsNothing);

    store.setMessages([
      ..._soloUserMessages(20),
      AiMessage(
        id: 'm20',
        role: AiRole.assistant,
        parts: const [AiTextPart(text: 'new tip')],
      ),
    ]);
    await pumpUntilSettled(tester);

    expect(find.byKey(kSessionHistoryNewMessagesDotKey), findsOneWidget);
  });

  testWidgets('jump button stays hidden within the bottom threshold', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(20));

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 40));
    await pumpUntilSettled(tester);

    expect(find.byKey(kSessionHistoryScrollToBottomButtonKey), findsNothing);
  });

  testWidgets('jump button stays hidden when the thread does not overflow', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(2));

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    expect(find.byKey(kSessionHistoryScrollToBottomButtonKey), findsNothing);
  });

  testWidgets('jump button right edge follows the centered chat column', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(20));

    // 1000px column, default 704px thread cap: the composer card and the
    // transcript content both end at (1000 - 704) / 2 from the right, and the
    // button sits one 12px spacing step further inward.
    await tester.pumpWidget(_harness(runtime: store, width: 1000, height: 700));
    await pumpUntilSettled(tester);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await pumpUntilSettled(tester);

    final buttonRight = tester
        .getTopRight(find.byKey(kSessionHistoryScrollToBottomButtonKey))
        .dx;
    expect(buttonRight, closeTo(1000 - 160, 0.5));
  });

  testWidgets('sending a message after scrolling up re-sticks to the new tip', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(20));

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    // User scrolls up to read history → stick released.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await pumpUntilSettled(tester);

    var position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    expect(position.pixels, lessThan(position.maxScrollExtent));

    // User sends a message → user bubble appended to the tip.
    store.setMessages([
      ..._soloUserMessages(20),
      AiMessage(
        id: 'sent',
        role: AiRole.user,
        parts: const [AiTextPart(text: 'hello')],
      ),
    ]);
    await pumpUntilSettled(tester);

    position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    // The sent bubble must be visible: the thread re-sticks to the bottom.
    expect(position.pixels, closeTo(position.maxScrollExtent, 2.0));
  });

  testWidgets('tapping the jump button scrolls to tip and resumes stick', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(20));

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await pumpUntilSettled(tester);

    store.setMessages([
      ..._soloUserMessages(20),
      AiMessage(
        id: 'm20',
        role: AiRole.assistant,
        parts: const [AiTextPart(text: 'new tip')],
      ),
    ]);
    await pumpUntilSettled(tester);

    expect(find.byKey(kSessionHistoryNewMessagesDotKey), findsOneWidget);

    await tester.tap(find.byKey(kSessionHistoryScrollToBottomButtonKey));
    await pumpUntilSettled(tester);

    expect(find.byKey(kSessionHistoryScrollToBottomButtonKey), findsNothing);

    final viewport = tester.widget<VirtualThreadViewport>(
      find.byType(VirtualThreadViewport),
    );
    expect(viewport.suppressMeasureScrollCorrection, isTrue);

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    expect(position.pixels, closeTo(position.maxScrollExtent, 2.0));
  });

  testWidgets('scrolling to tip hides the jump button and resumes stick', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(20));

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await pumpUntilSettled(tester);

    store.setMessages([
      ..._soloUserMessages(20),
      AiMessage(
        id: 'm20',
        role: AiRole.assistant,
        parts: const [AiTextPart(text: 'new tip')],
      ),
    ]);
    await pumpUntilSettled(tester);

    expect(find.byKey(kSessionHistoryScrollToBottomButtonKey), findsOneWidget);

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await pumpUntilSettled(tester);

    expect(find.byKey(kSessionHistoryScrollToBottomButtonKey), findsNothing);

    final viewport = tester.widget<VirtualThreadViewport>(
      find.byType(VirtualThreadViewport),
    );
    expect(viewport.suppressMeasureScrollCorrection, isTrue);
  });

  testWidgets(
    'scroll suppresses hover effects then resumes cursor lock after idle',
    (tester) async {
      final store = ExternalStoreAiThreadRuntime()
        ..setMessages(_soloUserMessages(20));

      await tester.pumpWidget(_harness(runtime: store));
      await pumpUntilSettled(tester);

      expect(
        tester.widget<ScrollCursorLock>(find.byType(ScrollCursorLock)).active,
        isFalse,
      );

      await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
      await tester.pump();

      expect(
        tester.widget<ScrollCursorLock>(find.byType(ScrollCursorLock)).active,
        isTrue,
      );

      await tester.pump(const Duration(milliseconds: 160));
      await tester.pump();

      expect(
        tester.widget<ScrollCursorLock>(find.byType(ScrollCursorLock)).active,
        isFalse,
      );
    },
  );

  testWidgets(
    'nested reasoning scroll does not flap the transcript cursor lock',
    (tester) async {
      // The live reasoning body auto-follows its newest line with a
      // `jumpTo` inside a max-height box. Those ScrollStart/Update/End
      // notifications bubble up to the transcript's listener; they must not
      // be mistaken for a history scroll (which forces the basic cursor over
      // tool-call click targets and releases stick-to-end).
      final longReasoning = List.generate(
        120,
        (i) => 'thinking line $i',
      ).join('\n');
      final store = ExternalStoreAiThreadRuntime()
        ..setMessages([
          AiMessage(
            id: 'a1',
            role: AiRole.assistant,
            parts: [AiReasoningPart(text: longReasoning)],
          ),
        ]);

      await tester.pumpWidget(
        _harness(runtime: store, liveChrome: SessionHistoryLiveChrome.running),
      );
      await _pumpLive(tester);
      // Let any transcript stick jump finish and hover effects resume.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      final innerScrollable = find.descendant(
        of: find.byType(AiReasoningPartView),
        matching: find.byType(Scrollable),
      );
      expect(innerScrollable, findsOneWidget);

      ScrollCursorLock lock() =>
          tester.widget<ScrollCursorLock>(find.byType(ScrollCursorLock));
      expect(lock().active, isFalse);

      final position = tester.state<ScrollableState>(innerScrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();

      expect(lock().active, isFalse);
      await tester.pump(const Duration(milliseconds: 200));
      expect(lock().active, isFalse);
    },
  );

  testWidgets('running footer visible when liveChrome is running', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(5));

    await tester.pumpWidget(
      _harness(runtime: store, liveChrome: SessionHistoryLiveChrome.running),
    );
    // Indeterminate spinner animates forever — do not pumpAndSettle.
    await tester.pump();

    expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
    expect(find.textContaining('Running ·'), findsOneWidget);
  });

  testWidgets('seat swap starts a fresh turn clock', (tester) async {
    var now = DateTime(2026, 1, 1, 12);
    final first = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(5));
    final second = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));

    await tester.pumpWidget(
      _harness(
        runtime: first,
        liveChrome: SessionHistoryLiveChrome.running,
        clock: () => now,
      ),
    );
    await tester.pump();
    expect(find.text('Running · 00:00'), findsOneWidget);

    now = now.add(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Running · 00:10'), findsOneWidget);

    await tester.pumpWidget(
      _harness(
        runtime: second,
        liveChrome: SessionHistoryLiveChrome.running,
        clock: () => now,
      ),
    );
    await tester.pump();
    expect(find.text('Running · 00:00'), findsOneWidget);
  });

  testWidgets('running footer spinner ticks paint without rebuilding widgets', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(5));

    await tester.pumpWidget(
      _harness(runtime: store, liveChrome: SessionHistoryLiveChrome.running),
    );
    await tester.pump();

    final paintFinder = find.descendant(
      of: find.byKey(kSessionHistoryRunningFooterKey),
      matching: find.byType(CustomPaint),
    );
    expect(paintFinder, findsOneWidget);
    final paintBefore = tester.widget<CustomPaint>(paintFinder);
    final painterBefore = paintBefore.painter;

    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(paintFinder, findsOneWidget);
    final paintAfter = tester.widget<CustomPaint>(paintFinder);
    expect(
      identical(paintBefore, paintAfter),
      isTrue,
      reason:
          'vsync ticks must repaint the running/starting spinner, not '
          'rebuild CustomPaint / AnimatedBuilder',
    );
    expect(identical(painterBefore, paintAfter.painter), isTrue);
    expect(
      find.descendant(
        of: find.byKey(kSessionHistoryRunningFooterKey),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
  });

  testWidgets('background footer visible when liveChrome is background', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(5));

    await tester.pumpWidget(
      _harness(runtime: store, liveChrome: SessionHistoryLiveChrome.background),
    );
    await tester.pump();

    expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
    expect(find.text('Background work running…'), findsOneWidget);
    // Background work is not a turn: no animated spinner.
    expect(
      find.descendant(
        of: find.byKey(kSessionHistoryRunningFooterKey),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
  });

  testWidgets('background footer names the running task', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));

    await tester.pumpWidget(
      _harness(
        runtime: store,
        liveChrome: SessionHistoryLiveChrome.background,
        backgroundLabel: 'Run full client test suite',
      ),
    );
    await tester.pump();

    expect(
      find.text('Background work running… · Run full client test suite'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(kSessionHistoryRunningFooterKey),
        matching: find.byType(SessionBackgroundWorkMarker),
      ),
      findsOneWidget,
    );
  });

  testWidgets('starting footer visible when liveChrome is starting', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(5));

    await tester.pumpWidget(
      _harness(runtime: store, liveChrome: SessionHistoryLiveChrome.starting),
    );
    await tester.pump();

    expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
    expect(find.text('Starting…'), findsOneWidget);
  });

  testWidgets('provisioningLabel replaces the starting footer text', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(5));

    await tester.pumpWidget(
      _harness(
        runtime: store,
        liveChrome: SessionHistoryLiveChrome.starting,
        provisioningLabel: 'Preparing remote environment…',
      ),
    );
    await _pumpLive(tester);

    expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
    expect(find.text('Preparing remote environment…'), findsOneWidget);
    expect(find.text('Starting…'), findsNothing);
  });

  testWidgets('footer keeps its existing label when provisioningLabel is null', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(5));

    await tester.pumpWidget(
      _harness(
        runtime: store,
        liveChrome: SessionHistoryLiveChrome.starting,
      ),
    );
    await _pumpLive(tester);

    expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
    expect(find.text('Starting…'), findsOneWidget);
  });

  testWidgets('sync runtime notify while sibling builds does not throw', (
    tester,
  ) async {
    // Seat runtime is seat-scoped; sync notify may still fire during sibling
    // deferred mount. A seat reload during one tab's build must not
    // markNeedsBuild a retained SessionHistoryThread under another branch
    // (TpDeferredForegroundMount keep-alive).
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));
    var notifyDuringBuild = false;

    Widget tree() {
      return MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        theme: ThemeData(extensions: [AiMessageTheme.test()]),
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                width: 600,
                height: 300,
                child: SessionHistoryThread(
                  runtime: store,
                  hasOlder: false,
                  isLoadingOlder: false,
                  onLoadOlder: () async {},
                ),
              ),
              Builder(
                builder: (context) {
                  if (notifyDuringBuild) {
                    store.setLoading();
                  }
                  return const SizedBox(height: 8);
                },
              ),
            ],
          ),
        ),
      );
    }

    await tester.pumpWidget(tree());
    await pumpUntilSettled(tester);

    notifyDuringBuild = true;
    await tester.pumpWidget(tree());
    await tester.pump();
  });

  testWidgets('oversized user message collapses to a fade mask and expands', (
    tester,
  ) async {
    // A giant single user message (e.g. a bundled-skill paste) must not render
    // in full: SessionHistoryThread provides AiHistoryRenderScope so the
    // budgeted mask collapse kicks in instead of laying out the whole
    // document (which froze open for ~10 s on a 785 KB user message).
    final rows = [for (var r = 0; r < 20; r++) '| c$r-a | c$r-b |'].join('\n');
    final markdown = '| A | B |\n| --- | --- |\n$rows';
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages([
        AiMessage(
          id: 'huge',
          role: AiRole.user,
          parts: [AiTextPart(text: markdown)],
        ),
      ]);

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    // Collapsed by default: budgeted preview masked with an expand chevron.
    expect(find.byIcon(Icons.expand_more), findsOneWidget);
    expect(find.text('c0-a'), findsOneWidget);
    expect(find.text('c19-a'), findsNothing);

    await tester.tap(find.byIcon(Icons.expand_more));
    await pumpUntilSettled(tester);

    expect(find.text('c19-a'), findsOneWidget);
    expect(find.byKey(kMaskCollapseBarKey), findsOneWidget);
  });

  testWidgets('flatten user message via scope renders no mask', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages([
        AiMessage(
          id: 'huge',
          role: AiRole.user,
          parts: [
            AiTextPart(
              text:
                  '| A |\n| --- |\n${List.generate(12, (i) => '| c$i |').join('\n')}',
            ),
          ],
        ),
      ]);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        theme: ThemeData(extensions: [AiMessageTheme.test()]),
        home: Scaffold(
          body: MarkdownDisplayModeScope(
            userMessageMode: ContentDisplayMode.flatten,
            child: SizedBox(
              width: 600,
              height: 400,
              child: SessionHistoryThread(
                runtime: store,
                hasOlder: false,
                isLoadingOlder: false,
                onLoadOlder: () async {},
              ),
            ),
          ),
        ),
      ),
    );
    await pumpUntilSettled(tester);

    // flatten mode: the user message renders fully — no mask chevron.
    expect(find.byIcon(Icons.expand_more), findsNothing);
    expect(find.text('c0'), findsOneWidget);
    expect(find.text('c11'), findsOneWidget);
  });

  testWidgets('jumpTo during layout does not schedule build mid-frame', (
    tester,
  ) async {
    // Measure/stick jumps and Scrollable.jumpTo dispatch ScrollStart during
    // layout. Hover suppress must not ValueNotifier→setState mid-frame
    // ("Build scheduled during frame").
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(20));
    var jumpDuringLayout = false;

    Widget tree() {
      return MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        theme: ThemeData(extensions: [AiMessageTheme.test()]),
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                width: 600,
                height: 300,
                child: SessionHistoryThread(
                  runtime: store,
                  hasOlder: false,
                  isLoadingOlder: false,
                  onLoadOlder: () async {},
                ),
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  if (jumpDuringLayout) {
                    final state = tester.state<ScrollableState>(
                      find.byType(Scrollable).first,
                    );
                    final pos = state.position;
                    final target = (pos.pixels - 40).clamp(
                      0.0,
                      pos.maxScrollExtent,
                    );
                    if ((pos.pixels - target).abs() > 0.5) {
                      pos.jumpTo(target);
                    }
                  }
                  return const SizedBox(height: 8);
                },
              ),
            ],
          ),
        ),
      );
    }

    await tester.pumpWidget(tree());
    await pumpUntilSettled(tester);

    // Break stick + let hover resume so suppress path mutates notifier.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await pumpUntilSettled(tester);
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump();

    jumpDuringLayout = true;
    await tester.pumpWidget(tree());
    await tester.pump();
  });

  testWidgets('visibleOwnerId follows the first visible user turn', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages([
        ...List.generate(
          12,
          (i) => AiMessage(
            id: 'u$i',
            role: AiRole.user,
            parts: [AiTextPart(text: 'msg $i')],
          ),
        ),
      ]);
    final owner = ValueNotifier<String?>(null);
    addTearDown(owner.dispose);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        theme: ThemeData(extensions: [AiMessageTheme.test()]),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 600,
              height: 160,
              child: SessionHistoryThread(
                runtime: store,
                hasOlder: false,
                isLoadingOlder: false,
                visibleOwnerId: owner,
              ),
            ),
          ),
        ),
      ),
    );
    await pumpUntilSettled(tester);

    expect(owner.value, isNotNull);
    // stick-to-end: first visible turn is a later user id (viewport still
    // shows more than one message, so not necessarily the last id).
    expect(List.generate(12, (i) => 'u$i'), contains(owner.value));
    expect(owner.value, isNot('u0'));

    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();

    expect(owner.value, 'u0');
  });

  testWidgets(
    'visibleOwnerId notify with a sibling listener does not throw during build',
    (tester) async {
      final store = ExternalStoreAiThreadRuntime()
        ..setMessages([
          ...List.generate(
            8,
            (i) => AiMessage(
              id: 'u$i',
              role: AiRole.user,
              parts: [AiTextPart(text: 'msg $i')],
            ),
          ),
        ]);
      final owner = ValueNotifier<String?>(null);
      addTearDown(owner.dispose);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          locale: const Locale('en'),
          theme: ThemeData(extensions: [AiMessageTheme.test()]),
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 160,
              child: Stack(
                children: [
                  SessionHistoryThread(
                    runtime: store,
                    hasOlder: false,
                    isLoadingOlder: false,
                    visibleOwnerId: owner,
                  ),
                  ValueListenableBuilder<String?>(
                    valueListenable: owner,
                    builder: (context, _, _) => const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await pumpUntilSettled(tester);
      expect(tester.takeException(), isNull);
      expect(owner.value, isNotNull);
    },
  );

  testWidgets('scrolling up while the tip streams keeps the reading position', (
    tester,
  ) async {
    var tip = List.filled(20, 'line').join('\n');
    List<AiMessage> messages() => [
      ..._soloUserMessages(20),
      AiMessage(
        id: 'tip',
        role: AiRole.assistant,
        parts: [AiTextPart(text: tip)],
      ),
    ];
    final store = ExternalStoreAiThreadRuntime()..setMessages(messages());

    await tester.pumpWidget(_harness(runtime: store));
    await pumpUntilSettled(tester);

    final scrollable = find.byType(Scrollable).first;
    var position = tester.state<ScrollableState>(scrollable).position;
    expect(position.pixels, closeTo(position.maxScrollExtent, 2.0));

    // Stream the tip while the user drags up: every update re-arms the
    // stick frames. They must release the offset instead of jumping to the
    // tip (jumpTo → goIdle cancels the in-flight drag, so the thread could
    // never be scrolled while a turn is streaming).
    final gesture = await tester.startGesture(tester.getCenter(scrollable));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      tip = '$tip\nline $i';
      store.setMessages(messages());
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 16));

    position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent - position.pixels, greaterThan(30.0));
  });

  testWidgets(
    'live tip folds finished reasoning but keeps the active one open',
    (tester) async {
      final store = ExternalStoreAiThreadRuntime()
        ..setMessages([
          AiMessage(
            id: 'a1',
            role: AiRole.assistant,
            parts: const [
              AiReasoningPart(text: 'finished thought'),
              AiReasoningPart(text: 'active thought'),
            ],
          ),
        ]);

      await tester.pumpWidget(
        _harness(runtime: store, liveChrome: SessionHistoryLiveChrome.running),
      );
      await _pumpLive(tester);

      expect(find.textContaining('active thought'), findsOneWidget);
      expect(find.textContaining('finished thought'), findsNothing);

      await tester.pumpWidget(_harness(runtime: store));
      await pumpUntilSettled(tester);

      expect(find.textContaining('Thinking process'), findsOneWidget);
      expect(find.textContaining('active thought'), findsNothing);
      expect(find.textContaining('finished thought'), findsNothing);
    },
  );

  testWidgets('mobile thread attaches a long-press gesture to messages', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));

    await tester.pumpWidget(
      _harness(runtime: store, mobilePerformanceMode: true),
    );
    await pumpUntilSettled(tester);

    final finder = find.byKey(const ValueKey('chat-message-gestures:m0'));
    expect(finder, findsOneWidget);
    expect(
      tester.widget<GestureDetector>(finder).onLongPressStart,
      isNotNull,
    );
  });

  testWidgets('desktop thread attaches no message gesture wrapper', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));

    await tester.pumpWidget(
      _harness(runtime: store, mobilePerformanceMode: false),
    );
    await pumpUntilSettled(tester);

    expect(
      find.byKey(const ValueKey('chat-message-gestures:m0')),
      findsNothing,
    );
  });

  testWidgets('long press opens the action menu, not the text selection toolbar', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));

    await tester.pumpWidget(
      _harness(runtime: store, mobilePerformanceMode: true),
    );
    await pumpUntilSettled(tester);

    await tester.longPress(find.text('msg 0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(TpActionMenuItem), findsWidgets);
    expect(find.text('Select all'), findsNothing);
  });

  testWidgets('desktop right-click menu offers Find in chat', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));
    var invoked = 0;

    await tester.pumpWidget(
      _harness(
        runtime: store,
        mobilePerformanceMode: false,
        onFindRequested: () => invoked++,
      ),
    );
    await pumpUntilSettled(tester);

    final text = find.text('msg 0');
    final gesture = await tester.startGesture(
      tester.getCenter(text),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Find in chat'), findsOneWidget);
    await tester.tap(find.text('Find in chat'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(invoked, 1);
  });

  testWidgets('desktop right-click menu omits Find in chat without callback', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));

    await tester.pumpWidget(
      _harness(runtime: store, mobilePerformanceMode: false),
    );
    await pumpUntilSettled(tester);

    final text = find.text('msg 0');
    final gesture = await tester.startGesture(
      tester.getCenter(text),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));

    // Prove the menu actually opened; otherwise the absence check below could
    // pass vacuously when a regression stops the context menu from opening.
    expect(isTpActionMenuOpen, isTrue);
    expect(find.byType(TpActionMenuItem), findsWidgets);
    expect(find.text('Find in chat'), findsNothing);
    dismissTpActionMenuIfOpen();
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('desktop right-click menu offers Jump to user message', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));
    var invoked = 0;

    await tester.pumpWidget(
      _harness(
        runtime: store,
        mobilePerformanceMode: false,
        onJumpToUserRequested: () => invoked++,
      ),
    );
    await pumpUntilSettled(tester);

    final text = find.text('msg 0');
    final gesture = await tester.startGesture(
      tester.getCenter(text),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));

    expect(isTpActionMenuOpen, isTrue);
    expect(find.text('Jump to user message'), findsOneWidget);
    await tester.tap(find.text('Jump to user message'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(invoked, 1);
  });

  testWidgets('desktop right-click menu omits Jump without callback', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(_soloUserMessages(3));

    await tester.pumpWidget(
      _harness(runtime: store, mobilePerformanceMode: false),
    );
    await pumpUntilSettled(tester);

    final text = find.text('msg 0');
    final gesture = await tester.startGesture(
      tester.getCenter(text),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));

    expect(isTpActionMenuOpen, isTrue);
    expect(find.byType(TpActionMenuItem), findsWidgets);
    expect(find.text('Jump to user message'), findsNothing);
    dismissTpActionMenuIfOpen();
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('desktop right-click menu omits Jump when no user messages', (
    tester,
  ) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages([
        AiMessage(
          id: 'a0',
          role: AiRole.assistant,
          parts: const [AiTextPart(text: 'assistant only')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        runtime: store,
        mobilePerformanceMode: false,
        onJumpToUserRequested: () {},
      ),
    );
    await pumpUntilSettled(tester);

    final text = find.text('assistant only');
    final gesture = await tester.startGesture(
      tester.getCenter(text),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));

    expect(isTpActionMenuOpen, isTrue);
    expect(find.byType(TpActionMenuItem), findsWidgets);
    expect(find.text('Jump to user message'), findsNothing);
    dismissTpActionMenuIfOpen();
    await tester.pump(const Duration(milliseconds: 300));
  });

  // The per-turn body cache must invalidate when a message flips to a failed
  // delivery status, otherwise the cached body keeps a stale "Retry" menu
  // item. Controller-mandated coverage; the brief's three integration tests
  // do not exercise _bodyCacheKeyForTurn's delivery-status key.
  testWidgets('tapping a user bubble opens the edit sheet and dims other messages', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(const [
        AiMessage(
          id: 'u1',
          role: AiRole.user,
          parts: [AiTextPart(text: 'first')],
        ),
        AiMessage(
          id: 'a1',
          role: AiRole.assistant,
          parts: [AiTextPart(text: 'answer')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        runtime: store,
        mobilePerformanceMode: true,
        branches: const SeatBranches(
          turns: {
            'u1': SeatBranchVersion(
              index: 1,
              count: 1,
              commit: 'c1',
              siblings: ['c1'],
            ),
          },
        ),
        onEditUserMessage: (_, __, {required reopenEditor}) async => true,
      ),
    );
    await pumpUntilSettled(tester);

    await tester.tap(find.text('first'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const ValueKey('chat-edit-sheet-field')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('chat-edit-sheet-field')))
          .controller!
          .text,
      'first',
    );
    // Only the sheet owns a TextField: the inline editor stays off on mobile.
    expect(find.byType(TextField), findsOneWidget);
    expect(
      find.byKey(const ValueKey('chat-message-dim:a1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('chat-message-dim:u1')),
      findsNothing,
    );
  });

  testWidgets('desktop keeps the inline editor instead of the bottom sheet', (tester) async {
    final store = ExternalStoreAiThreadRuntime()
      ..setMessages(const [
        AiMessage(
          id: 'u1',
          role: AiRole.user,
          parts: [AiTextPart(text: 'first')],
        ),
      ]);

    await tester.pumpWidget(
      _harness(
        runtime: store,
        mobilePerformanceMode: false,
        branches: const SeatBranches(
          turns: {
            'u1': SeatBranchVersion(
              index: 1,
              count: 1,
              commit: 'c1',
              siblings: ['c1'],
            ),
          },
        ),
        onEditUserMessage: (_, __, {required reopenEditor}) async => true,
      ),
    );
    await pumpUntilSettled(tester);

    await tester.tap(find.byTooltip('Edit message'));
    await tester.pump();

    expect(find.byType(TextField), findsOneWidget);
    expect(
      find.byKey(const ValueKey('chat-edit-sheet-field')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('chat-message-dim:u1')), findsNothing);
  });

  testWidgets(
    'mobile edit submit calls onEditUserMessage and leaves the transcript undimmed',
    (tester) async {
      final store = ExternalStoreAiThreadRuntime()
        ..setMessages(const [
          AiMessage(
            id: 'u1',
            role: AiRole.user,
            parts: [AiTextPart(text: 'first')],
          ),
          AiMessage(
            id: 'a1',
            role: AiRole.assistant,
            parts: [AiTextPart(text: 'answer')],
          ),
        ]);
      final submitted = <String>[];
      final gate = Completer<bool>();

      await tester.pumpWidget(
        _harness(
          runtime: store,
          mobilePerformanceMode: true,
          branches: _singleVersionBranches('u1'),
          onEditUserMessage: (id, text, {required reopenEditor}) {
            submitted.add('$id:$text');
            return gate.future;
          },
        ),
      );
      await pumpUntilSettled(tester);

      await tester.tap(find.text('first'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.enterText(
        find.byKey(const ValueKey('chat-edit-sheet-field')),
        'edited',
      );
      await tester.tap(find.byKey(const ValueKey('chat-edit-sheet-send')));
      await tester.pump();

      gate.complete(true);
      await tester.pumpAndSettle();

      expect(submitted, ['u1:edited']);
      expect(find.byKey(const ValueKey('chat-edit-sheet-field')), findsNothing);
      expect(find.byKey(const ValueKey('chat-message-dim:a1')), findsNothing);
      expect(
        find.byKey(const ValueKey('chat-message-gestures:u1')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'dismissing the edit sheet clears the editor latch without dimming',
    (tester) async {
      final store = ExternalStoreAiThreadRuntime()
        ..setMessages(const [
          AiMessage(
            id: 'u1',
            role: AiRole.user,
            parts: [AiTextPart(text: 'first')],
          ),
          AiMessage(
            id: 'a1',
            role: AiRole.assistant,
            parts: [AiTextPart(text: 'answer')],
          ),
        ]);

      await tester.pumpWidget(
        _harness(
          runtime: store,
          mobilePerformanceMode: true,
          branches: _singleVersionBranches('u1'),
          onEditUserMessage: (_, __, {required reopenEditor}) async => true,
        ),
      );
      await pumpUntilSettled(tester);

      await tester.tap(find.text('first'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('chat-message-dim:a1')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('chat-edit-sheet-close')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('chat-edit-sheet-field')), findsNothing);
      expect(find.byKey(const ValueKey('chat-message-dim:a1')), findsNothing);
      expect(
        find.byKey(const ValueKey('chat-message-gestures:u1')),
        findsOneWidget,
      );
    },
  );
}

SeatBranches _singleVersionBranches(String messageId) {
  return SeatBranches(
    turns: {
      messageId: const SeatBranchVersion(
        index: 1,
        count: 1,
        commit: 'c1',
        siblings: ['c1'],
      ),
    },
  );
}
