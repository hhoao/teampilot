import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test('driver exposes the injected structured-content capability', () {
    expect(_driver().supportsStructuredContent, isTrue);
    expect(
      _driver(
        eventDecoder: const UnsupportedTuiEventDecoder(),
      ).supportsStructuredContent,
      isFalse,
    );
  });

  test('attach rejects a non-TUI protocol context', () async {
    final channel = InMemoryByteChannel();
    final driver = _driver();

    await expectLater(
      driver.attach(
        channel,
        const ProtocolSessionContext(
          protocol: AgentProtocol.acp,
          launchPlanDigest: 'digest',
          securityPolicy: LaunchSecurityPolicy.fullAccess,
        ),
      ),
      throwsA(isA<ArgumentError>()),
    );
    await channel.close();
  });

  test('attach accepts a process whose argv already resumed its session', () async {
    final channel = InMemoryByteChannel();
    final driver = _driver();
    final seat = await driver.attach(
      channel,
      const ProtocolSessionContext(
        protocol: AgentProtocol.tui,
        launchPlanDigest: 'digest',
        securityPolicy: LaunchSecurityPolicy.fullAccess,
        nativeSession: NativeSessionHandle('native-1'),
      ),
    );

    expect(seat, isA<TuiSeatChannel>());
    await seat.close();
    await channel.close();
  });

  test(
    'attach feeds bytes to the surface and buffers an early ready signal',
    () async {
      final channel = InMemoryByteChannel();
      final surface = ScriptedTuiSurface.fromRows(['> ready'], cursorRow: 0);
      final events = ControlledTuiProtocolEvents();
      final seat = await _driver(
        surface: surface,
        events: events.stream,
      ).attach(channel, _context);

      channel.emitStdout(utf8.encode('ready\n'));
      await Future<void>.delayed(Duration.zero);

      expect(surface.fed.single, utf8.encode('ready\n'));
      expect(surface.syncCalls, greaterThan(0));
      expect(await seat.signals.first, isA<SeatReadySignal>());

      await seat.close();
      await events.close();
    },
  );

  test(
    'attach forwards structured observations to the event decoder',
    () async {
      final channel = InMemoryByteChannel();
      final events = ControlledTuiProtocolEvents();
      final decoder = _RecordingEventDecoder();
      final seat = await _driver(
        events: events.stream,
        eventDecoder: decoder,
      ).attach(channel, _context);
      final next = seat.events.first;
      const cursor = EventCursor(source: EventSource.hook, value: 'native-1');
      const observation = TuiContentObserved(
        payload: {'type': 'text', 'text': 'native'},
        sourceCursor: cursor,
        nativeEventId: 'native-1',
      );

      events.emit(observation);
      final event = await next;

      expect(decoder.observations, [observation]);
      expect(event.payload, const TextDelta('decoded by injected seam'));
      expect(event.sourceCursor, cursor);
      expect(event.nativeEventId, 'native-1');
      await seat.close();
      await events.close();
    },
  );

  // Drives the readiness dwell through FakeAsync so the periodic poll timer and
  // the elapsed-time check share one clock. With wall-clock `Future.delayed`
  // the dwell could fire while the window was still "> one" on a slow or
  // starved isolate (Windows CI), so the first `isEmpty` assertion raced.
  test('readiness dwell restarts when the probe window changes', () {
    fakeAsync((async) {
      final now = async.getClock(DateTime.utc(2026, 1, 1)).now;
      final channel = InMemoryByteChannel();
      final surface = ScriptedTuiSurface.fromRows(['> one'], cursorRow: 0);
      final events = ControlledTuiProtocolEvents();
      final config = TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        bootQuietAfter: Duration.zero,
        readinessPollInterval: const Duration(milliseconds: 1),
        readiness: const TuiInputReadiness(
          readyNeedles: ['> '],
          readyDwell: Duration(milliseconds: 30),
        ),
      );
      late SeatChannel seat;
      _driver(
        config: config,
        surface: surface,
        events: events.stream,
        now: now,
      ).attach(channel, _context).then((value) => seat = value);
      async.flushMicrotasks();
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      async.flushMicrotasks();

      channel.emitStdout(utf8.encode('ready\n'));
      async.elapse(const Duration(milliseconds: 10));
      surface.show(['> two'], cursorRow: 0);
      async.elapse(const Duration(milliseconds: 20));
      expect(signals.whereType<SeatReadySignal>(), isEmpty);
      async.elapse(const Duration(milliseconds: 20));
      expect(signals.whereType<SeatReadySignal>(), hasLength(1));

      sub.cancel();
      seat.close();
      events.close();
      async.flushMicrotasks();
    });
  });
}

const _context = ProtocolSessionContext(
  protocol: AgentProtocol.tui,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

TuiProtocolDriver _driver({
  TuiProtocolConfig config = const TuiProtocolConfig(
    timing: TuiAutomationTiming.controlledTiming,
    bootQuietAfter: Duration.zero,
    readinessPollInterval: Duration(milliseconds: 1),
  ),
  ScriptedTuiSurface? surface,
  Stream<TuiProtocolEvent>? events,
  TuiEventDecoder eventDecoder = const ConservativeTuiEventDecoder(),
  DateTime Function()? now,
}) => TuiProtocolDriver(
  config: config,
  surfaceFactory: (_) => surface ?? ScriptedTuiSurface.fromRows(['> ready']),
  eventsFactory: (_) => events ?? const Stream<TuiProtocolEvent>.empty(),
  eventDecoder: eventDecoder,
  now: now,
);

final class _RecordingEventDecoder implements TuiEventDecoder {
  final observations = <TuiContentObserved>[];

  @override
  bool get supportsStructuredContent => true;

  @override
  List<SeatContentEvent> decode(TuiContentObserved observation) {
    observations.add(observation);
    return const [
      SeatContentEvent(payload: TextDelta('decoded by injected seam')),
    ];
  }
}
