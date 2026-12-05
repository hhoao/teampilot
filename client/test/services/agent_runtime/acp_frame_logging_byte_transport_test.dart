import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/agent_runtime/acp_frame_logging_byte_transport.dart';
import 'package:teampilot/services/acp/acp_frame_logger.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

void main() {
  test('forwards bytes unchanged and logs all three channels', () async {
    final inner = InMemoryByteChannel();
    final logger = AcpFrameLogger(mirrorToLog: true);
    final channel = await AcpFrameLoggingByteTransport(
      _Transport(inner),
      logger,
    ).open(_spawnPlan());

    final received = <Uint8List>[];
    final subscription = channel.input.listen(received.add);

    final outgoing = Uint8List.fromList(utf8.encode('{"id":1}\n'));
    channel.write(outgoing);
    expect(inner.written.single, outgoing);
    expect(logger.snapshot(direction: AcpFrameDirection.outgoing), [
      '{"id":1}',
    ]);

    final first = Uint8List.fromList(utf8.encode('{"a":'));
    final second = Uint8List.fromList(utf8.encode('1}\r\n{"b":2}\n'));
    inner.emitStdout(first);
    inner.emitStdout(second);
    await pumpEventQueue();

    expect(received, [first, second]);
    expect(logger.snapshot(direction: AcpFrameDirection.incoming), [
      '{"a":1}',
      '{"b":2}',
    ]);

    inner.emitStderr(Uint8List.fromList(utf8.encode('adapter warning\n')));
    await pumpEventQueue();
    expect(logger.snapshot(direction: AcpFrameDirection.stderr), [
      'adapter warning',
    ]);

    await subscription.cancel();
    await channel.close();
  });

  test('does not tap or redact while mirroring is off', () async {
    final inner = InMemoryByteChannel();
    final logger = AcpFrameLogger(mirrorToLog: false);
    final channel = await AcpFrameLoggingByteTransport(
      _Transport(inner),
      logger,
    ).open(_spawnPlan());

    final received = <Uint8List>[];
    final subscription = channel.input.listen(received.add);

    final outgoing = Uint8List.fromList(utf8.encode('{"id":1}\n'));
    channel.write(outgoing);
    expect(inner.written.single, outgoing);

    final incoming = Uint8List.fromList(
      utf8.encode('{"apiKey":"super-secret"}\n'),
    );
    inner.emitStdout(incoming);
    inner.emitStderr(
      Uint8List.fromList(utf8.encode('GEMINI_API_KEY=secret\n')),
    );
    await pumpEventQueue();

    expect(received, [incoming]);
    expect(logger.snapshot(), isEmpty);

    await subscription.cancel();
    await channel.close();
  });

  test('tapping follows the process-wide mirror switch at runtime', () async {
    addTearDown(() => AcpFrameLogger.mirrorEnabled = false);
    AcpFrameLogger.mirrorEnabled = false;

    final inner = InMemoryByteChannel();
    final logger = AcpFrameLogger();
    final channel = await AcpFrameLoggingByteTransport(
      _Transport(inner),
      logger,
    ).open(_spawnPlan());
    final subscription = channel.input.listen((_) {});

    inner.emitStdout(Uint8List.fromList(utf8.encode('{"off":1}\n')));
    await pumpEventQueue();
    expect(logger.snapshot(direction: AcpFrameDirection.incoming), isEmpty);

    AcpFrameLogger.mirrorEnabled = true;
    inner.emitStdout(Uint8List.fromList(utf8.encode('{"on":1}\n')));
    await pumpEventQueue();
    expect(logger.snapshot(direction: AcpFrameDirection.incoming), [
      '{"on":1}',
    ]);

    await subscription.cancel();
    await channel.close();
  });

  test('redacts secrets in tapped frames', () async {
    final inner = InMemoryByteChannel();
    final logger = AcpFrameLogger(mirrorToLog: true);
    final channel = await AcpFrameLoggingByteTransport(
      _Transport(inner),
      logger,
    ).open(_spawnPlan());
    final subscription = channel.input.listen((_) {});

    inner.emitStdout(
      Uint8List.fromList(utf8.encode('{"apiKey":"super-secret"}\n')),
    );
    inner.emitStderr(
      Uint8List.fromList(utf8.encode('GEMINI_API_KEY=super-secret\n')),
    );
    await pumpEventQueue();

    expect(
      logger.snapshot(direction: AcpFrameDirection.incoming).single,
      contains('[REDACTED]'),
    );
    expect(
      logger.snapshot(direction: AcpFrameDirection.stderr).single,
      contains('[REDACTED]'),
    );

    await subscription.cancel();
    await channel.close();
  });

  test('flushes an unterminated trailing line when input ends', () async {
    final inner = InMemoryByteChannel();
    final logger = AcpFrameLogger(mirrorToLog: true);
    final channel = await AcpFrameLoggingByteTransport(
      _Transport(inner),
      logger,
    ).open(_spawnPlan());
    final subscription = channel.input.listen((_) {});

    inner.emitStdout(Uint8List.fromList(utf8.encode('{"tail":true}')));
    await pumpEventQueue();
    await inner.close();
    await pumpEventQueue();

    expect(logger.snapshot(direction: AcpFrameDirection.incoming), [
      '{"tail":true}',
    ]);
    await subscription.cancel();
    await channel.close();
  });
}

final class _Transport implements ByteTransport {
  _Transport(this.channel);

  final ByteChannel channel;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async => channel;
}

SpawnPlan _spawnPlan() => SpawnPlan(
  executable: 'fake',
  arguments: [],
  environment: {},
  workingDirectory: '/work',
  channelRequirements: ChannelRequirements(
    requiresPty: false,
    supportsInput: true,
    supportsOutput: true,
    supportsError: true,
  ),
);
