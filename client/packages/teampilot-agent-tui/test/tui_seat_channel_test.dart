import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test(
    'submit waits for readiness and writes only after the surface is ready',
    () async {
      final h = _Harness();
      final submitted = h.seat.submit(
        const SeatSubmission(deliveryId: 'd1', text: 'hello'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(h.channel.written, isEmpty);

      await h.becomeReady();
      expect((await submitted).status, SeatSubmissionStatus.submitted);
      await _waitFor(() => h.pasteCount == 1);
      await h.seat.close();
      await h.events.close();
    },
  );

  test(
    'hook ACK and idle map to acknowledged running and completed signals',
    () async {
      final h = _Harness();
      final signals = <SeatSignal>[];
      final sub = h.seat.signals.listen(signals.add);
      await h.becomeReady();

      expect(
        (await h.seat.submit(
          const SeatSubmission(deliveryId: 'd1', text: 'hello'),
        )).status,
        SeatSubmissionStatus.submitted,
      );
      h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
      h.events.emit(const TuiIdleObserved(deliveryId: 'd1'));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(
        signals.whereType<PromptAcknowledgedSignal>().single.deliveryId,
        'd1',
      );
      expect(signals.whereType<TurnStartedSignal>().single.deliveryId, 'd1');
      expect(signals.whereType<TurnCompletedSignal>().single.deliveryId, 'd1');
      expect(
        signals.indexWhere((s) => s is PromptAcknowledgedSignal),
        lessThan(signals.indexWhere((s) => s is TurnStartedSignal)),
      );
      expect(
        signals.indexWhere((s) => s is TurnStartedSignal),
        lessThan(signals.indexWhere((s) => s is TurnCompletedSignal)),
      );

      await sub.cancel();
      await h.seat.close();
      await h.events.close();
    },
  );

  test('byte-channel exit maps to SeatClosedSignal', () async {
    final h = _Harness();
    final closed = h.seat.signals.firstWhere(
      (signal) => signal is SeatClosedSignal,
    );

    h.channel.finish(7);

    expect(await closed, isA<SeatClosedSignal>());
    await h.seat.close();
    await h.events.close();
  });

  test('close is idempotent and prevents later submits', () async {
    final h = _Harness();
    await h.becomeReady();

    await h.seat.close();
    await h.seat.close();
    final result = await h.seat.submit(
      const SeatSubmission(deliveryId: 'late', text: 'ignored'),
    );

    expect(result.status, SeatSubmissionStatus.failed);
    expect(h.pasteCount, 0);
    await h.events.close();
  });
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
        crAckConfig: TuiCrAckConfig(hookSubmitAck: true),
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

  Future<void> becomeReady() async {
    final ready = seat.signals.firstWhere(
      (signal) => signal is SeatReadySignal,
    );
    channel.emitStdout(utf8.encode('ready\n'));
    surface.show(['> ready'], cursorRow: 0);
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
