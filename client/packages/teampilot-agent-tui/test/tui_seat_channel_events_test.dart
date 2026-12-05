import 'dart:async';
import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test(
    'channel emits structured text, tool lifecycle, and usage events',
    () async {
      final h = _harness();
      final received = <SeatContentEvent>[];
      h.seat.events.listen(received.add);
      final occurredAt = DateTime.utc(2026, 11, 27, 12);
      const cursor = EventCursor(source: EventSource.hook, value: 'native-1');

      h.events.emit(
        TuiContentObserved(
          payload: const {'type': 'text', 'text': 'hello'},
          sourceCursor: cursor,
          nativeEventId: 'content-1',
          occurredAt: occurredAt,
        ),
      );
      h.events.emit(
        const TuiContentObserved(
          payload: {
            'type': 'tool_start',
            'tool': {'id': 'tool-1', 'name': 'shell', 'status': 'running'},
          },
        ),
      );
      h.events.emit(
        const TuiContentObserved(
          payload: {
            'type': 'tool_update',
            'tool': {
              'id': 'tool-1',
              'name': 'shell',
              'status': 'completed',
              'outputText': 'exit 0',
            },
          },
        ),
      );
      h.events.emit(
        const TuiContentObserved(
          payload: {'type': 'tool_complete', 'toolCallId': 'tool-1'},
        ),
      );
      h.events.emit(
        const TuiContentObserved(
          payload: {
            'type': 'usage',
            'usage': {'inputTokens': 10, 'outputTokens': 2},
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(received.map((event) => event.payload), [
        const TextDelta('hello'),
        const ToolStarted(
          ToolCallSnapshot(
            id: 'tool-1',
            name: 'shell',
            status: ToolCallStatus.running,
          ),
        ),
        const ToolUpdated(
          ToolCallSnapshot(
            id: 'tool-1',
            name: 'shell',
            status: ToolCallStatus.completed,
            outputText: 'exit 0',
          ),
        ),
        const ToolCompleted(toolCallId: 'tool-1'),
        UsageUpdated(UsageSnapshot(inputTokens: 10, outputTokens: 2)),
      ]);
      expect(received.first.sourceCursor, cursor);
      expect(received.first.nativeEventId, 'content-1');
      expect(received.first.occurredAt, occurredAt);
    },
  );

  test(
    'missing cursors prefer native ids then use local monotonic values',
    () async {
      final h = _harness();
      final received = <SeatContentEvent>[];
      h.seat.events.listen(received.add);
      const nativeCursor = EventCursor(
        source: EventSource.hook,
        value: 'native-9',
      );
      final occurredAt = DateTime.utc(2026, 11, 27, 12, 1);

      h.events.emit(
        const TuiContentObserved(payload: {'type': 'text', 'text': 'local-1'}),
      );
      h.events.emit(
        const TuiContentObserved(
          payload: {'type': 'text', 'text': 'native-only'},
          nativeEventId: 'native-only',
        ),
      );
      h.events.emit(
        const TuiContentObserved(payload: {'type': 'text', 'text': 'local-2'}),
      );
      h.events.emit(
        TuiContentObserved(
          payload: const {'type': 'text', 'text': 'native'},
          sourceCursor: nativeCursor,
          nativeEventId: 'native-9',
          occurredAt: occurredAt,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(received.map((event) => event.sourceCursor), [
        const EventCursor(source: EventSource.tui, value: 'tui-1'),
        const EventCursor(source: EventSource.tui, value: 'native-only'),
        const EventCursor(source: EventSource.tui, value: 'tui-2'),
        nativeCursor,
      ]);
      expect(received.map((event) => event.nativeEventId), [
        null,
        'native-only',
        null,
        'native-9',
      ]);
      expect(received.last.occurredAt, occurredAt);
    },
  );

  test(
    'content pending before listen and after cancel is flushed once',
    () async {
      final h = _harness();
      h.events.emit(
        const TuiContentObserved(payload: {'type': 'text', 'text': 'before'}),
      );
      await Future<void>.delayed(Duration.zero);

      expect((await h.seat.events.first).payload, const TextDelta('before'));

      final received = <SeatContentEvent>[];
      final subscription = h.seat.events.listen(received.add);
      h.events.emit(
        const TuiContentObserved(payload: {'type': 'text', 'text': 'during'}),
      );
      await Future<void>.delayed(Duration.zero);
      expect(received.map((event) => event.payload), [
        const TextDelta('during'),
      ]);

      await subscription.cancel();
      h.events.emit(
        const TuiContentObserved(payload: {'type': 'text', 'text': 'after'}),
      );
      await Future<void>.delayed(Duration.zero);

      expect((await h.seat.events.first).payload, const TextDelta('after'));
    },
  );

  test('screen bytes and unknown structured types emit no content', () async {
    final h = _harness();
    final received = <SeatContentEvent>[];
    h.seat.events.listen(received.add);

    h.channel.emitStdout(
      utf8.encode('tool shell running\nusage input=10 output=2\n'),
    );
    h.events.emit(
      const TuiContentObserved(
        payload: {'type': 'futureEvent', 'text': 'do not guess'},
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(received, isEmpty);

    h.events.emit(
      const TuiContentObserved(
        payload: {'type': 'text', 'text': 'tool shell running'},
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(received.single.payload, const TextDelta('tool shell running'));
  });

  test('close does not wait for paused stream subscribers', () async {
    final h = _harness();
    final signalsDone = Completer<void>();
    final eventsDone = Completer<void>();
    final signalSub = h.seat.signals.listen(
      (_) {},
      onDone: signalsDone.complete,
    )..pause();
    final eventSub = h.seat.events.listen((_) {}, onDone: eventsDone.complete)
      ..pause();
    addTearDown(signalSub.cancel);
    addTearDown(eventSub.cancel);

    await h.seat.close().timeout(const Duration(seconds: 2));
    expect(signalsDone.isCompleted, isFalse);
    expect(eventsDone.isCompleted, isFalse);

    signalSub.resume();
    eventSub.resume();
    await signalsDone.future.timeout(const Duration(seconds: 2));
    await eventsDone.future.timeout(const Duration(seconds: 2));
  });

  test(
    'close delivers accepted content and closes the events stream',
    () async {
      final h = _harness();
      final received = <SeatContentEvent>[];
      final done = Completer<void>();
      h.seat.events.listen(received.add, onDone: done.complete);
      h.events.emit(
        const TuiContentObserved(payload: {'type': 'text', 'text': 'accepted'}),
      );

      await h.seat.close();
      await done.future;
      h.events.emit(
        const TuiContentObserved(payload: {'type': 'text', 'text': 'late'}),
      );

      expect(received.single.payload, const TextDelta('accepted'));
      await expectLater(h.seat.events, emitsDone);
    },
  );
}

_Harness _harness() {
  final harness = _Harness();
  addTearDown(() async {
    await harness.seat.close();
    await harness.events.close();
  });
  return harness;
}

final class _Harness {
  _Harness()
    : channel = InMemoryByteChannel(),
      surface = ScriptedTuiSurface.fromRows(['> ready'], cursorRow: 0),
      events = ControlledTuiProtocolEvents() {
    seat = TuiSeatChannel(
      byteChannel: channel,
      surface: surface,
      protocolEvents: events.stream,
      eventDecoder: const ConservativeTuiEventDecoder(),
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        bootQuietAfter: Duration.zero,
        readinessPollInterval: Duration(milliseconds: 1),
      ),
    );
  }

  final InMemoryByteChannel channel;
  final ScriptedTuiSurface surface;
  final ControlledTuiProtocolEvents events;
  late final TuiSeatChannel seat;
}
