import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'headless_output_decoder.dart';
import 'headless_protocol_config.dart';
import 'headless_seat_channel.dart';

final class HeadlessProtocolDriver implements ProtocolDriver {
  const HeadlessProtocolDriver({
    required this.decoderFactory,
    this.config = const HeadlessProtocolConfig(),
  });

  final HeadlessOutputDecoder Function() decoderFactory;
  final HeadlessProtocolConfig config;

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
    return HeadlessSeatChannel(
      byteChannel: channel,
      decoder: decoderFactory(),
      config: config,
    );
  }
}
