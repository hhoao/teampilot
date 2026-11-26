import 'dart:async';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test(
    'composite connector resolves opens attaches and returns channel',
    () async {
      final transport = _FakeTransport();
      final driver = _FakeDriver();
      final resolver = _FakeResolver();
      final connector = CompositeSeatConnector(
        transport: transport,
        driver: driver,
        launchSpecResolver: resolver,
      );

      final channel = await connector.connect(_binding);

      expect(resolver.binding, _binding);
      expect(transport.spec, _spec);
      expect(driver.channel, same(transport.channel));
      expect(
        driver.context,
        const ProtocolSessionContext(
          protocol: AgentProtocol.acp,
          launchPlanDigest: 'digest',
          securityPolicy: LaunchSecurityPolicy.fullAccess,
        ),
      );
      expect(driver.context, isNot(same(_binding)));
      expect(channel, same(driver.seatChannel));
      expect(
        transport.channel.closeCalls,
        0,
        reason: 'a successful attach must not close the byte channel',
      );
    },
  );

  test('attach failure closes the byte channel', () async {
    final transport = _FakeTransport();
    final driver = _FakeDriver()..fail = true;
    final connector = CompositeSeatConnector(
      transport: transport,
      driver: driver,
      launchSpecResolver: _FakeResolver(),
    );

    await expectLater(connector.connect(_binding), throwsA(isA<StateError>()));
    expect(transport.channel.closeCalls, 1);
  });

  test('attach error survives a failing byte-channel cleanup', () async {
    final transport = _FakeTransport();
    final attachError = StateError('attach failed');
    transport.channel.closeError = StateError('cleanup failed');
    final driver = _FakeDriver()..error = attachError;
    final connector = CompositeSeatConnector(
      transport: transport,
      driver: driver,
      launchSpecResolver: _FakeResolver(),
    );

    await expectLater(connector.connect(_binding), throwsA(same(attachError)));
    expect(transport.channel.closeCalls, 1);
  });
}

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

const _spec = TransportLaunchSpec(
  executable: 'fake',
  arguments: ['--acp'],
  environment: {},
  workingDirectory: '/work',
);

final class _FakeTransport implements ByteTransport {
  final channel = _FakeByteChannel();
  TransportLaunchSpec? spec;

  @override
  Future<ByteChannel> open(TransportLaunchSpec spec) async {
    this.spec = spec;
    return channel;
  }
}

final class _FakeByteChannel implements ByteChannel {
  final inputController = StreamController<Uint8List>.broadcast();
  final stderrController = StreamController<Uint8List>.broadcast();
  final exit = Completer<int>();
  int closeCalls = 0;
  Object? closeError;

  @override
  Stream<Uint8List> get input => inputController.stream;

  @override
  Stream<Uint8List> get stderr => stderrController.stream;

  @override
  Future<int> get exitCode => exit.future;

  @override
  void write(Uint8List data) {}

  @override
  Future<void> closeInput() async {
    throw UnsupportedError('This fake does not support stdin half-close');
  }

  @override
  Future<void> close() async {
    closeCalls++;
    if (!exit.isCompleted) exit.complete(0);
    final error = closeError;
    if (error != null) throw error;
  }
}

final class _FakeResolver implements SeatLaunchSpecResolver {
  SeatBinding? binding;

  @override
  TransportLaunchSpec resolve(SeatBinding binding) {
    this.binding = binding;
    return _spec;
  }
}

final class _FakeDriver implements ProtocolDriver {
  ByteChannel? channel;
  ProtocolSessionContext? context;
  bool fail = false;
  Object? error;
  final seatChannel = _FakeSeatChannel();

  @override
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  ) async {
    this.channel = channel;
    this.context = context;
    final failure = error ?? (fail ? StateError('attach failed') : null);
    if (failure != null) throw failure;
    return seatChannel;
  }
}

final class _FakeSeatChannel implements SeatChannel {
  @override
  Stream<SeatSignal> get signals => const Stream.empty();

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
