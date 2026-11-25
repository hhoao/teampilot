import 'dart:async';
import 'dart:convert';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

/// Adapts a contracts [ByteChannel] to an [acpd.Transport].
///
/// The decoder is streaming: a UTF-8 code point may be split across two
/// [ByteChannel.input] chunks, so decoding must happen on the transformed
/// byte stream rather than per chunk. Malformed bytes are replaced rather
/// than rejected, so bad input becomes a malformed frame instead of a fatal
/// stream error that would drop the ACP connection.
final class AcpByteChannelTransport implements acpd.Transport {
  AcpByteChannelTransport(this._channel);

  final ByteChannel _channel;
  bool _closed = false;

  late final Stream<acpd.TransportFrame> _incoming = _channel.input
      .cast<List<int>>()
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .where((line) => line.trim().isNotEmpty)
      .map((line) => acpd.decodeFrame(line))
      .asBroadcastStream();

  @override
  Stream<acpd.TransportFrame> get incoming => _incoming;

  @override
  void send(acpd.TransportFrame frame) {
    if (_closed) {
      throw StateError('ACP byte transport is closed');
    }
    _channel.write(utf8.encode(frame.toLine()));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _channel.close();
  }
}
