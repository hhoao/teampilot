import 'dart:async';

import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('supervisor reuses a live seat and replaces an ended seat', () async {
    final supervisor = _supervisor();
    final first = supervisor.open(_binding, _seat);

    expect(supervisor.get(_seat), same(first));
    await first.close();

    final second = supervisor.open(_binding, _seat);
    expect(second, isNot(same(first)));
    expect(supervisor.get(_seat), same(second));
    await supervisor.dispose();
  });

  test('closeSession closes every member seat', () async {
    final supervisor = _supervisor();
    final a = supervisor.open(
      _binding,
      const SeatRef(sessionId: 's', memberId: 'a'),
    );
    final b = supervisor.open(
      _binding,
      const SeatRef(sessionId: 's', memberId: 'b'),
    );

    await supervisor.closeSession('s');

    expect(a.snapshot.lifecycle, SeatLifecycleState.ended);
    expect(b.snapshot.lifecycle, SeatLifecycleState.ended);
    expect(
      supervisor.get(const SeatRef(sessionId: 's', memberId: 'a')),
      isNull,
    );
    await supervisor.dispose();
  });
}

final _seat = SeatRef(sessionId: 's', memberId: 'm');

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

SeatRuntimeSupervisor _supervisor() {
  final idGenerator = _IdGenerator();
  return SeatRuntimeSupervisor(
    connector: _FakeConnector(),
    recovery: _FakeRecovery(),
    logger: _FakeLogger(),
    idGenerator: idGenerator.call,
  );
}

final class _FakeConnector implements SeatConnector {
  @override
  Future<SeatChannel> connect(SeatBinding binding) async => _FakeChannel();
}

final class _FakeChannel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast();

  @override
  Stream<SeatSignal> get signals => controller.stream;

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async =>
      const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async {}
}

final class _FakeRecovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.recovered;
}

final class _FakeLogger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _IdGenerator {
  int _value = 0;

  String call() => 'generated-${++_value}';
}
