import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'headless_output.dart';
import 'headless_output_decoder.dart';
import 'headless_protocol_config.dart';
import 'headless_seat_channel.dart';

final class HeadlessProtocolDriver implements ProtocolDriver {
  const HeadlessProtocolDriver({
    required this.decoderFactory,
    this.config = const HeadlessProtocolConfig(),
    this.onLine,
  });

  final HeadlessOutputDecoder Function() decoderFactory;
  final HeadlessProtocolConfig config;
  final void Function(String line)? onLine;

  @override
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  ) async {
    if (context.protocol != AgentProtocol.headless) {
      throw ArgumentError.value(
        context.protocol,
        'context.protocol',
        'expected AgentProtocol.headless',
      );
    }
    if (context.nativeSession != null) {
      throw UnsupportedError(
        'Headless native-session resume is not part of the Plan 5B driver',
      );
    }
    final decoder = decoderFactory();
    return HeadlessSeatChannel(
      byteChannel: channel,
      decoder: _ObservingDecoder(decoder, onLine),
      config: config,
    );
  }
}

final class _ObservingDecoder implements HeadlessOutputDecoder {
  const _ObservingDecoder(this._decoder, this._onLine);

  final HeadlessOutputDecoder _decoder;
  final void Function(String)? _onLine;

  @override
  HeadlessOutput decode(String line) {
    final output = _decoder.decode(line);
    _onLine?.call(line);
    return output;
  }

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => _decoder.finalize(
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}
