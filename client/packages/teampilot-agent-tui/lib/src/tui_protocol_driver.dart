import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'tui_event_decoder.dart';
import 'tui_protocol_config.dart';
import 'tui_protocol_event.dart';
import 'tui_seat_channel.dart';
import 'tui_surface.dart';

final class TuiProtocolDriver implements ProtocolDriver {
  const TuiProtocolDriver({
    required this.config,
    required this.surfaceFactory,
    required this.eventsFactory,
    required this.eventDecoder,
  });

  final TuiProtocolConfig config;
  final TuiSurface Function(ByteChannel channel) surfaceFactory;
  final Stream<TuiProtocolEvent> Function(ByteChannel channel) eventsFactory;
  final TuiEventDecoder eventDecoder;

  bool get supportsStructuredContent => eventDecoder.supportsStructuredContent;

  @override
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  ) async {
    if (context.protocol != AgentProtocol.tui) {
      throw ArgumentError.value(
        context.protocol,
        'context.protocol',
        'expected AgentProtocol.tui',
      );
    }
    if (context.nativeSession != null) {
      throw UnsupportedError(
        'TUI native-session resume is not part of the Plan 5A driver',
      );
    }
    return TuiSeatChannel(
      byteChannel: channel,
      surface: surfaceFactory(channel),
      protocolEvents: eventsFactory(channel),
      eventDecoder: eventDecoder,
      config: config,
    );
  }
}
