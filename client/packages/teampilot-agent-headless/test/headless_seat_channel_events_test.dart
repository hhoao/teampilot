import 'dart:async';
import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:test/test.dart';

import 'support/headless_byte_channel.dart';

void main() {
  test('raw lines emit typed text with monotonic cursors and close', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = _seat(byteChannel);
    _watch(seat);
    final events = _watchEvents(seat);
    await seat.submit(_submission('prompt'));

    byteChannel.emitStdout(utf8.encode('first\n\nlast\n'));
    await byteChannel.finish(0);
    await _waitFor(() => seat.result != null);

    expect(events.map((event) => event.payload), const [
      TextDelta('first'),
      TextDelta('last'),
    ]);
    expect(events.map((event) => event.sourceCursor), const [
      EventCursor(source: EventSource.headless, value: '1'),
      EventCursor(source: EventSource.headless, value: '2'),
    ]);
  });

  test('flushes pending events and preserves native cursor metadata', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = HeadlessSeatChannel(
      byteChannel: byteChannel,
      decoder: const _EventsDecoder(),
    );
    _watch(seat);
    await seat.submit(_submission('prompt'));

    byteChannel.emitStdout(utf8.encode('events\n'));
    await Future<void>.delayed(Duration.zero);
    final events = _watchEvents(seat);
    await _waitFor(() => events.length == 2);

    expect(events[0].payload, const TextDelta('first'));
    expect(events[0].nativeEventId, 'native-1');
    expect(
      events[0].sourceCursor,
      const EventCursor(source: EventSource.headless, value: '1'),
    );
    expect(events[1].payload, const TextDelta('second'));
    expect(events[1].nativeEventId, 'native-2');
    expect(
      events[1].sourceCursor,
      const EventCursor(source: EventSource.acp, value: 'native-cursor'),
    );

    await byteChannel.finish(0);
    await _waitFor(() => seat.result != null);
  });

  test('JSONL finalization does not duplicate streamed text', () async {
    final byteChannel = HeadlessByteChannel();
    final seat = HeadlessSeatChannel(
      byteChannel: byteChannel,
      decoder: JsonlHeadlessOutputDecoder(),
    );
    _watch(seat);
    final events = _watchEvents(seat);
    await seat.submit(_submission('prompt'));

    byteChannel.emitStdout(
      utf8.encode(
        '{"event":"text","text":"final"}\n'
        '{"event":"result","result":"final"}\n',
      ),
    );
    await byteChannel.finish(0);
    await _waitFor(() => seat.result != null);

    expect(events.map((event) => event.payload), const [TextDelta('final')]);
    expect(seat.result?.text, 'final');
  });
}

HeadlessSeatChannel _seat(HeadlessByteChannel byteChannel) =>
    HeadlessSeatChannel(
      byteChannel: byteChannel,
      decoder: const RawHeadlessOutputDecoder(),
    );

SeatSubmission _submission(String text) =>
    SeatSubmission(deliveryId: 'd1', text: text);

List<SeatSignal> _watch(HeadlessSeatChannel seat) {
  final signals = <SeatSignal>[];
  final done = Completer<void>();
  seat.signals.listen(signals.add, onDone: done.complete);
  addTearDown(() async {
    await seat.close();
    await done.future.timeout(const Duration(seconds: 1));
  });
  return signals;
}

List<SeatContentEvent> _watchEvents(HeadlessSeatChannel seat) {
  final events = <SeatContentEvent>[];
  final done = Completer<void>();
  seat.events.listen(events.add, onDone: done.complete);
  addTearDown(() async {
    await seat.close();
    await done.future.timeout(const Duration(seconds: 1));
  });
  return events;
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}

final class _EventsDecoder implements HeadlessOutputDecoder {
  const _EventsDecoder();

  @override
  HeadlessOutput decode(String line) => const HeadlessOutput(
    line: '',
    events: [
      SeatContentEvent(payload: TextDelta('first'), nativeEventId: 'native-1'),
      SeatContentEvent(
        payload: TextDelta('second'),
        nativeEventId: 'native-2',
        sourceCursor: EventCursor(
          source: EventSource.acp,
          value: 'native-cursor',
        ),
      ),
    ],
  );

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => HeadlessResult(
    text: rawStdout.trim(),
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}
