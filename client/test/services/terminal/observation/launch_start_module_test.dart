import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/terminal/observation/modules/launch_start_module.dart';
import 'package:teampilot/services/terminal/observation/terminal_observation_bus.dart';
import 'package:teampilot/services/terminal/observation/terminal_observation_seat.dart';
import 'package:teampilot/services/chat/runtime/pty/terminal_launch_phase.dart';

void main() {
  late TerminalObservationSeat seat;
  late TerminalObservationBus bus;

  tearDown(() => bus.dispose());

  test('fatal startup chunk fails and does not confirm', () {
    final failures = <String>[];
    var confirmed = 0;
    seat = TerminalObservationSeat(
      sessionId: 's',
      memberId: 'm',
      phase: TerminalLaunchPhase.confirming,
      startupExecutable: 'claude-wrapper',
      cliName: 'Claude Code',
      validateLaunch: false,
      failLaunch: failures.add,
      confirmStarted: () => confirmed++,
    );
    bus = TerminalObservationBus(seat: seat);
    LaunchStartModule().bind(bus, seat);
    bus.dispatchOutput(
      Uint8List.fromList(
        utf8.encode('cannot be used with root/sudo privileges'),
      ),
    );
    expect(failures.single, contains('无法启动远端 Claude Code'));
    expect(failures.single, isNot(contains('无法启动远端 claude')));
    expect(confirmed, 0);
  });

  test('healthy starting chunk confirms and does not fail', () {
    final failures = <String>[];
    var confirmed = 0;
    seat = TerminalObservationSeat(
      sessionId: 's',
      memberId: 'm',
      phase: TerminalLaunchPhase.confirming,
      confirmStarted: () => confirmed++,
      failLaunch: failures.add,
    );
    bus = TerminalObservationBus(seat: seat);
    LaunchStartModule().bind(bus, seat);
    bus.dispatchOutput(Uint8List.fromList(utf8.encode('ready')));
    expect(failures, isEmpty);
    expect(confirmed, 1);
  });

  test('classify throw on output does not confirm or fail', () {
    final failures = <String>[];
    var confirmed = 0;
    seat = TerminalObservationSeat(
      sessionId: 's',
      memberId: 'm',
      phase: TerminalLaunchPhase.confirming,
      failLaunch: failures.add,
      confirmStarted: () => confirmed++,
    );
    bus = TerminalObservationBus(seat: seat);
    LaunchStartModule(
      classify:
          (
            text, {
            required executable,
            required cliName,
            required validateLaunch,
          }) {
            throw StateError('classifier boom');
          },
    ).bind(bus, seat);
    bus.dispatchOutput(Uint8List.fromList(utf8.encode('ready')));
    expect(confirmed, 0);
    expect(failures, isEmpty);
  });

  test('process exit while starting fails launch', () {
    final failures = <String>[];
    seat = TerminalObservationSeat(
      sessionId: 's',
      memberId: 'm',
      phase: TerminalLaunchPhase.confirming,
      failLaunch: failures.add,
      confirmStarted: () {},
    );
    bus = TerminalObservationBus(seat: seat);
    LaunchStartModule().bind(bus, seat);
    bus.notifyProcessExited(1);
    expect(failures, ['[process exited with code 1 during startup]']);
  });

  test('process exit while starting includes recent PTY output', () {
    final failures = <String>[];
    seat = TerminalObservationSeat(
      sessionId: 's',
      memberId: 'm',
      phase: TerminalLaunchPhase.confirming,
      failLaunch: failures.add,
      confirmStarted: () {},
    );
    bus = TerminalObservationBus(seat: seat);
    // Classifier returns null so exit path keeps the raw output.
    LaunchStartModule(
      classify:
          (
            text, {
            required executable,
            required cliName,
            required validateLaunch,
          }) => null,
    ).bind(bus, seat);
    bus.dispatchOutput(
      Uint8List.fromList(
        utf8.encode('Error: [unavailable] connect ETIMEDOUT 28.0.0.8:443'),
      ),
    );
    bus.notifyProcessExited(1);
    expect(failures, hasLength(1));
    expect(
      failures.single,
      'Error: [unavailable] connect ETIMEDOUT 28.0.0.8:443\n\n'
      '[process exited with code 1 during startup]',
    );
  });

  test('process exit code 0 uses unexpected-startup message', () {
    final failures = <String>[];
    seat = TerminalObservationSeat(
      sessionId: 's',
      memberId: 'm',
      phase: TerminalLaunchPhase.confirming,
      failLaunch: failures.add,
      confirmStarted: () {},
    );
    bus = TerminalObservationBus(seat: seat);
    LaunchStartModule().bind(bus, seat);
    bus.notifyProcessExited(0);
    expect(failures, ['[process exited unexpectedly during startup]']);
  });

  test('classify throw on process exit uses verbatim message', () {
    final failures = <String>[];
    var confirmed = 0;
    seat = TerminalObservationSeat(
      sessionId: 's',
      memberId: 'm',
      phase: TerminalLaunchPhase.confirming,
      failLaunch: failures.add,
      confirmStarted: () => confirmed++,
    );
    bus = TerminalObservationBus(seat: seat);
    LaunchStartModule(
      classify:
          (
            text, {
            required executable,
            required cliName,
            required validateLaunch,
          }) {
            throw StateError('classifier boom');
          },
    ).bind(bus, seat);
    bus.notifyProcessExited(1);
    expect(failures, ['[process exited with code 1 during startup]']);
    expect(confirmed, 0);
  });

  test('unbind stops launch-start fail and confirm', () {
    final failures = <String>[];
    var confirmed = 0;
    seat = TerminalObservationSeat(
      sessionId: 's',
      memberId: 'm',
      phase: TerminalLaunchPhase.confirming,
      failLaunch: failures.add,
      confirmStarted: () => confirmed++,
    );
    bus = TerminalObservationBus(seat: seat);
    LaunchStartModule().bind(bus, seat).unbind();
    bus.dispatchOutput(Uint8List.fromList(utf8.encode('ready')));
    bus.notifyProcessExited(1);
    expect(failures, isEmpty);
    expect(confirmed, 0);
  });
}
