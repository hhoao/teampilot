import 'dart:convert';
import 'dart:typed_data';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('send writes exactly one UTF-8 NDJSON frame', () {
    final channel = InMemoryByteChannel();
    final transport = AcpByteChannelTransport(channel);

    transport.send(
      acpd.TransportFrame.single(
        acpd.RpcNotification(method: 'ping', params: {'text': '你好'}),
      ),
    );

    expect(channel.written, hasLength(1));
    final line = utf8.decode(channel.written.single);
    expect(line, endsWith('\n'));
    final frame = acpd.decodeFrame(line);
    expect(frame, isA<acpd.SingleTransportFrame>());
    final message = (frame as acpd.SingleTransportFrame).message;
    expect(message, isA<acpd.RpcNotification>());
    expect((message as acpd.RpcNotification).params, {'text': '你好'});
  });

  test(
    'incoming reassembles a frame split inside a UTF-8 code point',
    () async {
      final channel = InMemoryByteChannel();
      final transport = AcpByteChannelTransport(channel);
      final bytes = utf8.encode(
        acpd.TransportFrame.single(
          acpd.RpcNotification(method: 'ping', params: {'text': '你好'}),
        ).toLine(),
      );
      // Byte 52 is inside the 3-byte encoding of '你' (bytes 51..53).
      const split = 52;
      final incoming = transport.incoming.first;

      channel.emitStdout(Uint8List.sublistView(bytes, 0, split));
      channel.emitStdout(Uint8List.sublistView(bytes, split));

      final frame = await incoming;
      final message =
          (frame as acpd.SingleTransportFrame).message as acpd.RpcNotification;
      expect((message.params! as Map)['text'], '你好');
    },
  );

  test(
    'invalid UTF-8 yields a malformed frame and keeps the stream alive',
    () async {
      final channel = InMemoryByteChannel();
      final transport = AcpByteChannelTransport(channel);
      final frames = transport.incoming.take(2).toList();

      // A lone 0xFF is not valid UTF-8. It must decode to U+FFFD and become
      // a malformed JSON frame, not a fatal stream error that drops the
      // following valid frame.
      channel.emitStdout(Uint8List.fromList([0xFF, 0x0A]));
      channel.emitStdout(
        Uint8List.fromList(
          utf8.encode(
            acpd.TransportFrame.single(
              acpd.RpcNotification(method: 'ping'),
            ).toLine(),
          ),
        ),
      );

      final decoded = await frames;
      expect(decoded, hasLength(2));
      expect(decoded.first, isA<acpd.MalformedTransportFrame>());
      final message =
          (decoded.last as acpd.SingleTransportFrame).message
              as acpd.RpcNotification;
      expect(message.method, 'ping');
    },
  );

  test('close is idempotent and later sends throw', () async {
    final channel = InMemoryByteChannel();
    final transport = AcpByteChannelTransport(channel);

    await transport.close();
    await transport.close();

    expect(
      () => transport.send(
        acpd.TransportFrame.single(acpd.RpcNotification(method: 'x')),
      ),
      throwsStateError,
    );
  });
}
