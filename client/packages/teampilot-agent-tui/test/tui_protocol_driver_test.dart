import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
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

  test(
    'attach rejects unsupported native-session resume without fallback',
    () async {
      final channel = InMemoryByteChannel();
      final driver = _driver();

      await expectLater(
        driver.attach(
          channel,
          const ProtocolSessionContext(
            protocol: AgentProtocol.tui,
            launchPlanDigest: 'digest',
            securityPolicy: LaunchSecurityPolicy.fullAccess,
            nativeSession: NativeSessionHandle('native-1'),
          ),
        ),
        throwsA(isA<UnsupportedError>()),
      );
      await channel.close();
    },
  );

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

  test('readiness dwell restarts when the probe window changes', () async {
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
    final seat = await _driver(
      config: config,
      surface: surface,
      events: events.stream,
    ).attach(channel, _context);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);

    channel.emitStdout(utf8.encode('ready\n'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    surface.show(['> two'], cursorRow: 0);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(signals.whereType<SeatReadySignal>(), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(signals.whereType<SeatReadySignal>(), hasLength(1));

    await sub.cancel();
    await seat.close();
    await events.close();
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
}) => TuiProtocolDriver(
  config: config,
  surfaceFactory: (_) => surface ?? ScriptedTuiSurface.fromRows(['> ready']),
  eventsFactory: (_) => events ?? const Stream<TuiProtocolEvent>.empty(),
);
