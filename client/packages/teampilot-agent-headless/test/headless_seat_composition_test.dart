import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/headless_byte_channel.dart';

void main() {
  test(
    'composite connector headless driver and seat runtime complete a prompt',
    () async {
      final channel = HeadlessByteChannel();
      final connector = CompositeSeatConnector(
        transport: _SingleTransport(channel),
        driver: const HeadlessProtocolDriver(
          decoderFactory: RawHeadlessOutputDecoder.new,
        ),
        launchSpecResolver: const _Resolver(),
      );
      final seat = SeatRuntime(
        binding: _binding,
        seat: const SeatRef(sessionId: 's', memberId: 'm'),
        connector: connector,
        recovery: _Recovery(),
        logger: _Logger(),
        idGenerator: () => 'generated',
      );
      addTearDown(seat.dispose);

      await seat.start();
      await _waitForSnapshot(
        seat,
        (snapshot) => snapshot.lifecycle == SeatLifecycleState.ready,
      );

      final receiptFuture = seat.submitPrompt(
        const PromptRequest(
          seat: SeatRef(sessionId: 's', memberId: 'm'),
          text: 'hello',
          idempotencyKey: 'd1',
        ),
      );
      await _waitFor(() => channel.written.isNotEmpty);
      expect(utf8.decode(channel.written.single), 'hello');
      expect(channel.closeInputCalls, 1);

      channel.emitStdout(utf8.encode('world\n'));
      await channel.finish(0);
      final receipt = await receiptFuture;

      expect(receipt.state, PromptDeliveryState.completed);
      expect(seat.snapshot.turn, TurnState.completed);
      await _waitForSnapshot(
        seat,
        (snapshot) => snapshot.lifecycle == SeatLifecycleState.ended,
      );
      expect(seat.snapshot.connection, ConnectionState.closed);
      expect(seat.snapshot.binding.protocol, AgentProtocol.headless);
    },
  );
}

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.headless,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

Future<void> _waitForSnapshot(
  SeatRuntime seat,
  bool Function(SeatSnapshot snapshot) predicate,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate(seat.snapshot) && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(seat.snapshot), isTrue);
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}

final class _SingleTransport implements ByteTransport {
  _SingleTransport(this.channel);

  final ByteChannel channel;

  @override
  Future<ByteChannel> open(TransportLaunchSpec spec) async => channel;
}

final class _Resolver implements SeatLaunchSpecResolver {
  const _Resolver();

  @override
  TransportLaunchSpec resolve(SeatBinding binding) => const TransportLaunchSpec(
    executable: 'fake',
    arguments: ['--headless'],
    environment: {},
    workingDirectory: '/work',
  );
}

final class _Recovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.recovered;
}

final class _Logger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
