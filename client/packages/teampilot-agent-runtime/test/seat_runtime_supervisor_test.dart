import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_event_test_support.dart';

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

  test('close disposes the seat and removes it from the supervisor', () async {
    final supervisor = _supervisor();
    final seat = supervisor.open(_binding, _seat);

    await supervisor.close(_seat);

    expect(seat.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(supervisor.get(_seat), isNull);
    await supervisor.dispose();
  });

  test('closeSession disposes every member seat', () async {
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

    expect(a.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(b.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(
      supervisor.get(const SeatRef(sessionId: 's', memberId: 'a')),
      isNull,
    );
    await supervisor.dispose();
  });

  test('open rejects a different binding for an existing seat', () {
    final supervisor = _supervisor();
    final first = supervisor.open(_binding, _seat);
    final different = _bindingWithDigest(_differentPlan.digest);

    expect(
      () => supervisor.open(different, _seat),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('different binding'),
        ),
      ),
    );
    expect(supervisor.get(_seat), same(first));
  });

  test('terminal seat can be reopened with a different binding', () async {
    final supervisor = _supervisor();
    final first = supervisor.open(_binding, _seat);
    await first.close();

    final rebind = _bindingWithDigest(_rebindPlan.digest);
    final second = supervisor.open(rebind, _seat);

    expect(second, isNot(same(first)));
    expect(supervisor.get(_seat), same(second));
    expect(second.snapshot.binding, rebind);
    expect(second.snapshot.binding.launchPlanDigest, _rebindPlan.digest);
    await supervisor.dispose();
  });

  test('replacement dispose errors are logged', () async {
    final connector = _ThrowingCloseConnector();
    final logger = _RecordingLogger();
    final supervisor = SeatRuntimeSupervisor(
      connector: connector,
      recovery: _FakeRecovery(),
      logger: logger,
      eventIngress: _eventIngress(),
      clock: _clock,
      idGenerator: _IdGenerator().call,
    );
    final first = supervisor.open(_binding, _seat);
    await first.start();

    // End without closing the channel, so replacing the seat must dispose it
    // and the channel close (which fails) must be reported through the logger.
    connector.channel.controller.add(const SeatClosedSignal());
    await Future<void>.delayed(Duration.zero);

    final second = supervisor.open(_binding, _seat);
    expect(second, isNot(same(first)));
    await Future<void>.delayed(Duration.zero);

    expect(logger.errors, hasLength(1));
    expect(logger.errors.single, contains('dispose'));
    await supervisor.dispose();
  });
}

RuntimeEventIngress _eventIngress() => RuntimeEventIngress(
  journal: MemoryEventJournal(),
  publisher: BroadcastEventPublisher(),
  idGenerator: _IdGenerator().call,
  clock: _clock,
);

DateTime _clock() => DateTime.utc(2026, 11, 27);

final _seat = SeatRef(sessionId: 's', memberId: 'm');

final _workTarget = WorkTargetRef(
  id: 'local',
  kind: WorkTargetKind.local,
  path: '/work',
  pathStyle: PlanPathStyle.posix,
);

final _launchPlan = _plan();
final _differentPlan = _plan(arguments: ['--different']);
final _rebindPlan = _plan(arguments: ['--rebind']);

final _binding = _bindingWithDigest(_launchPlan.digest);

SeatBinding _bindingWithDigest(String digest) => SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
  workTarget: _workTarget,
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: digest,
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: const AgentId('fake'),
    flavorId: 'fake',
    provider: ProviderSelection(id: 'fake'),
    model: const ModelSelection(id: 'fake', providerId: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  ),
);

LaunchPlan _plan({List<String> arguments = const []}) => LaunchPlan(
  intent: LaunchIntent(
    agentId: const AgentId('fake'),
    seat: const SeatScope(sessionId: 's', memberId: 'm'),
    target: _workTarget,
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
    provider: ProviderSelection(id: 'fake'),
    model: const ModelSelection(id: 'fake', providerId: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  ),
  spawn: SpawnPlan(
    executable: 'fake',
    arguments: arguments,
    environment: {},
    workingDirectory: '/work',
    channelRequirements: const ChannelRequirements(
      requiresPty: false,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  ),
  config: ApplyPlan(
    workRoot: '/work',
    pathStyle: PlanPathStyle.posix,
    operations: [],
  ),
  protocol: const ProtocolPlan(protocol: AgentProtocol.acp),
  security: SecurityPlan(policy: LaunchSecurityPolicy.fullAccess),
);

SeatRuntimeSupervisor _supervisor() {
  final idGenerator = _IdGenerator();
  return SeatRuntimeSupervisor(
    connector: _FakeConnector(),
    recovery: _FakeRecovery(),
    logger: _FakeLogger(),
    eventIngress: _eventIngress(),
    clock: _clock,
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
  Stream<SeatContentEvent> get events => const Stream.empty();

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

final class _ThrowingCloseConnector implements SeatConnector {
  final channel = _ThrowingCloseChannel();

  @override
  Future<SeatChannel> connect(SeatBinding binding) async => channel;
}

final class _ThrowingCloseChannel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast();
  bool _failNextClose = true;

  @override
  Stream<SeatSignal> get signals => controller.stream;

  @override
  Stream<SeatContentEvent> get events => const Stream.empty();

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async =>
      const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async {
    if (_failNextClose) {
      _failNextClose = false;
      throw StateError('channel close failed');
    }
  }
}

final class _RecordingLogger implements AgentRuntimeLogger {
  final errors = <String>[];

  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {
    errors.add(message);
  }

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _IdGenerator {
  int _value = 0;

  String call() => 'generated-${++_value}';
}
