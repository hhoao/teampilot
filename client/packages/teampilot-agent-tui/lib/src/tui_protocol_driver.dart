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
    this.now,
  });

  final TuiProtocolConfig config;
  final TuiSurface Function(ByteChannel channel) surfaceFactory;
  final Stream<TuiProtocolEvent> Function(ByteChannel channel) eventsFactory;
  final TuiEventDecoder eventDecoder;

  /// Time source for readiness dwell and boot-quiet windows. Defaults to wall
  /// `DateTime.now` in production; tests inject a FakeAsync clock so the timers
  /// and the elapsed checks share one deterministic source.
  final DateTime Function()? now;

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
    return TuiSeatChannel(
      byteChannel: channel,
      surface: surfaceFactory(channel),
      protocolEvents: eventsFactory(channel),
      eventDecoder: eventDecoder,
      config: config,
      now: now,
    );
  }
}
