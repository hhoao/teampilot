import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test(
    'a hook for another delivery cannot acknowledge the active delivery',
    () async {
      final h = _Harness();
      final signals = <SeatSignal>[];
      final sub = h.seat.signals.listen(signals.add);
      await h.becomeReady();
      await h.seat.submit(
        const SeatSubmission(deliveryId: 'd1', text: 'hello'),
      );

      h.events.emit(const TuiHookAcknowledged(deliveryId: 'stale'));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(signals.whereType<PromptAcknowledgedSignal>(), isEmpty);

      h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
      await Future<void>.delayed(Duration.zero);
      expect(
        signals.whereType<PromptAcknowledgedSignal>(),
        hasLength(1),
        reason:
            'signals=${signals.map((signal) => signal.runtimeType).toList()} '
            'writes=${h.channel.written.map((bytes) => utf8.decode(bytes)).toList()}',
      );
      expect(
        signals.whereType<PromptAcknowledgedSignal>().single.deliveryId,
        'd1',
      );
      await sub.cancel();
      await h.seat.close();
      await h.events.close();
    },
  );

  test(
    'hook-only mode fails an idle turn that never received the hook',
    () async {
      final h = _Harness();
      final signals = <SeatSignal>[];
      final sub = h.seat.signals.listen(signals.add);
      await h.becomeReady();
      await h.seat.submit(
        const SeatSubmission(deliveryId: 'd1', text: 'hello'),
      );

      h.events.emit(const TuiIdleObserved(deliveryId: 'd1'));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      final failure = signals.whereType<TurnFailedSignal>().single;
      expect(failure.deliveryId, 'd1');
      expect(failure.message, contains('authoritative submit hook'));
      expect(signals.whereType<TurnCompletedSignal>(), isEmpty);
      await sub.cancel();
      await h.seat.close();
      await h.events.close();
    },
  );

  test('a native cancel event maps to TurnCancelledSignal', () async {
    final h = _Harness();
    final signals = <SeatSignal>[];
    final sub = h.seat.signals.listen(signals.add);
    await h.becomeReady();
    await h.seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hello'));

    h.events.emit(const TuiTurnCancelled(deliveryId: 'd1'));
    await Future<void>.delayed(const Duration(milliseconds: 5));

    expect(signals.whereType<TurnCancelledSignal>().single.deliveryId, 'd1');
    await sub.cancel();
    await h.seat.close();
    await h.events.close();
  });

  test('content after turn cancel is fenced until the next turn', () async {
    final h = _Harness();
    final events = <SeatContentEvent>[];
    final sub = h.seat.events.listen(events.add);
    await h.becomeReady();
    await h.seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'first'));
    h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
    h.events.emit(
      const TuiContentObserved(payload: {'type': 'text', 'text': 'before'}),
    );

    await h.seat.submit(const SeatSubmission(deliveryId: 'd2', text: 'second'));
    await h.seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
    await _waitFor(() => h.pasteCount == 2);
    h.events.emit(
      const TuiContentObserved(payload: {'type': 'text', 'text': 'late'}),
    );
    await Future<void>.delayed(Duration.zero);
    expect(events.map((event) => event.payload), [const TextDelta('before')]);
    h.events.emit(const TuiHookAcknowledged(deliveryId: 'd2'));
    h.events.emit(
      const TuiContentObserved(payload: {'type': 'text', 'text': 'next'}),
    );
    await Future<void>.delayed(Duration.zero);
    expect(events.map((event) => event.payload), [
      const TextDelta('before'),
      const TextDelta('next'),
    ]);

    await sub.cancel();
    await h.seat.close();
    await h.events.close();
  });

  test(
    'content correlated with a cancelled delivery is rejected while the next is active',
    () async {
      final h = _Harness();
      final events = <SeatContentEvent>[];
      final sub = h.seat.events.listen(events.add);
      await h.becomeReady();
      await h.seat.submit(
        const SeatSubmission(deliveryId: 'd1', text: 'first'),
      );
      h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
      await h.seat.submit(
        const SeatSubmission(deliveryId: 'd2', text: 'second'),
      );

      await h.seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
      await _waitFor(() => h.pasteCount == 2);
      h.events.emit(
        const TuiContentObserved(
          deliveryId: 'd1',
          payload: {'type': 'text', 'text': 'late'},
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(events, isEmpty);

      h.events.emit(const TuiHookAcknowledged(deliveryId: 'd2'));
      h.events.emit(
        const TuiContentObserved(
          deliveryId: 'd2',
          payload: {'type': 'text', 'text': 'fresh'},
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(events.map((event) => event.payload), [const TextDelta('fresh')]);

      await sub.cancel();
      await h.seat.close();
      await h.events.close();
    },
  );

  test(
    'local cancel writes the interrupt plan and drains the next submission',
    () async {
      final h = _Harness(
        interruptPlan: const TuiInterruptPlan(
          steps: ['\x1b', '\x03'],
          gapBetweenSteps: Duration(milliseconds: 1),
        ),
      );
      final signals = <SeatSignal>[];
      final sub = h.seat.signals.listen(signals.add);
      await h.becomeReady();
      await h.seat.submit(
        const SeatSubmission(deliveryId: 'd1', text: 'first'),
      );
      h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
      await h.seat.submit(
        const SeatSubmission(deliveryId: 'd2', text: 'second'),
      );

      await h.seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
      await _waitFor(() => h.pasteCount == 2);

      expect(signals.whereType<TurnCancelledSignal>().single.deliveryId, 'd1');
      final texts = h.channel.written
          .map((bytes) => utf8.decode(bytes))
          .toList();
      expect(texts, contains('\x1b'));
      expect(texts, contains('\x03'));
      expect(texts.indexOf('\x1b'), lessThan(texts.indexOf('\x03')));

      h.events.emit(const TuiHookAcknowledged(deliveryId: 'd2'));
      h.events.emit(const TuiIdleObserved(deliveryId: 'd2'));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(signals.whereType<TurnCompletedSignal>().single.deliveryId, 'd2');
      await sub.cancel();
      await h.seat.close();
      await h.events.close();
    },
  );

  test(
    'hook arriving during CR polling closes the fence before any retry',
    () async {
      final h = _Harness();
      var hookSent = false;
      h.surface.onPaintWait = () async {
        if (h.crCount > 0 && !hookSent) {
          hookSent = true;
          h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
        }
      };
      final signals = <SeatSignal>[];
      final sub = h.seat.signals.listen(signals.add);
      await h.becomeReady();
      await h.seat.submit(
        const SeatSubmission(deliveryId: 'd1', text: 'hello'),
      );
      await _waitFor(() => hookSent);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(h.crCount, 1);
      expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
      await sub.cancel();
      await h.seat.close();
      await h.events.close();
    },
  );

  test('a controlled process-exit event maps to SeatClosedSignal', () async {
    final h = _Harness();
    final closed = h.seat.signals.firstWhere(
      (signal) => signal is SeatClosedSignal,
    );

    h.events.emit(const TuiProcessExited(exitCode: 9));

    expect(await closed, isA<SeatClosedSignal>());
    await h.seat.close();
    await h.events.close();
  });

  test(
    'respond fails explicitly instead of silently dropping an interaction',
    () async {
      final h = _Harness();
      await h.becomeReady();

      expect(
        () => h.seat.respond(
          const SeatInteractionResponse(
            interactionId: 'question-1',
            payload: {'optionId': 'yes'},
          ),
        ),
        throwsUnsupportedError,
      );
      await h.seat.close();
      await h.events.close();
    },
  );
}

final class _Harness {
  _Harness({
    TuiInterruptPlan interruptPlan = const TuiInterruptPlan(steps: ['\x03']),
  }) : channel = InMemoryByteChannel(),
       surface = ScriptedTuiSurface.fromRows(['> ready'], cursorRow: 0),
       events = ControlledTuiProtocolEvents() {
    seat = TuiSeatChannel(
      byteChannel: channel,
      surface: surface,
      protocolEvents: events.stream,
      eventDecoder: const ConservativeTuiEventDecoder(),
      config: TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        bootQuietAfter: Duration.zero,
        readinessPollInterval: const Duration(milliseconds: 1),
        crAckConfig: const TuiCrAckConfig(hookSubmitAck: true),
        interruptPlan: interruptPlan,
      ),
    );
  }

  final InMemoryByteChannel channel;
  final ScriptedTuiSurface surface;
  final ControlledTuiProtocolEvents events;
  late final TuiSeatChannel seat;

  int get pasteCount => channel.written
      .where((bytes) => utf8.decode(bytes).startsWith('\x1b[200~'))
      .length;
  int get crCount =>
      channel.written.where((bytes) => utf8.decode(bytes) == '\r').length;

  Future<void> becomeReady() async {
    final ready = seat.signals.firstWhere(
      (signal) => signal is SeatReadySignal,
    );
    channel.emitStdout(utf8.encode('ready\n'));
    surface.show(['> hello'], cursorRow: 0);
    await ready;
  }
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}
