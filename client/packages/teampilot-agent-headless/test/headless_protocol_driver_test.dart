import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:test/test.dart';

import 'support/headless_byte_channel.dart';

void main() {
  test('driver attaches only to the headless protocol', () async {
    final channel = HeadlessByteChannel();
    const driver = HeadlessProtocolDriver(
      decoderFactory: RawHeadlessOutputDecoder.new,
    );

    await expectLater(
      driver.attach(channel, _context(AgentProtocol.tui)),
      throwsA(isA<ArgumentError>()),
    );
    final seat = await driver.attach(channel, _context(AgentProtocol.headless));
    expect(seat, isA<HeadlessSeatChannel>());
    await seat.close();
  });

  test('driver creates an independent decoder for each seat', () async {
    var creations = 0;
    final driver = HeadlessProtocolDriver(
      decoderFactory: () {
        creations++;
        return _StatefulDecoder();
      },
    );
    final firstChannel = HeadlessByteChannel();
    final secondChannel = HeadlessByteChannel();
    final first =
        await driver.attach(firstChannel, _context(AgentProtocol.headless))
            as HeadlessSeatChannel;
    final second =
        await driver.attach(secondChannel, _context(AgentProtocol.headless))
            as HeadlessSeatChannel;

    await first.submit(const SeatSubmission(deliveryId: 'd1', text: 'first'));
    firstChannel.emitStdout(utf8.encode('first-answer\n'));
    await firstChannel.finish(0);
    await _waitFor(() => first.result != null);

    await second.submit(const SeatSubmission(deliveryId: 'd2', text: 'second'));
    await secondChannel.finish(0);
    await _waitFor(() => second.result != null);

    expect(creations, 2);
    expect(first.result?.text, 'first-answer');
    expect(second.result?.text, isEmpty);
  });

  test('driver rejects native-session resume explicitly', () async {
    final channel = HeadlessByteChannel();
    const driver = HeadlessProtocolDriver(
      decoderFactory: RawHeadlessOutputDecoder.new,
    );

    await expectLater(
      driver.attach(
        channel,
        _context(AgentProtocol.headless, nativeSession: 'session'),
      ),
      throwsA(isA<UnsupportedError>()),
    );
    await channel.close();
  });

  test(
    'composite connector closes a channel after attach validation fails',
    () async {
      final channel = HeadlessByteChannel();
      final connector = CompositeSeatConnector(
        transport: _SingleTransport(channel),
        driver: const HeadlessProtocolDriver(
          decoderFactory: RawHeadlessOutputDecoder.new,
        ),
        launchSpecResolver: const _Resolver(),
      );

      await expectLater(
        connector.connect(_binding(AgentProtocol.acp)),
        throwsA(isA<ArgumentError>()),
      );
      expect(channel.closeCalls, 1);
    },
  );

  test('non-positive timeout is rejected', () {
    expect(
      () => HeadlessSeatChannel(
        byteChannel: HeadlessByteChannel(),
        decoder: const RawHeadlessOutputDecoder(),
        config: const HeadlessProtocolConfig(timeout: Duration.zero),
      ),
      throwsA(isA<ArgumentError>()),
    );
  });
}

ProtocolSessionContext _context(
  AgentProtocol protocol, {
  String? nativeSession,
}) => ProtocolSessionContext(
  protocol: protocol,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  nativeSession: nativeSession == null
      ? null
      : NativeSessionHandle(nativeSession),
);

SeatBinding _binding(AgentProtocol protocol) => SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: protocol,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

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

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}

final class _StatefulDecoder implements HeadlessOutputDecoder {
  String? _result;

  @override
  HeadlessOutput decode(String line) {
    _result = line;
    return HeadlessOutput(line: line, resultText: line);
  }

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => HeadlessResult(
    text: _result ?? rawStdout.trim(),
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}
