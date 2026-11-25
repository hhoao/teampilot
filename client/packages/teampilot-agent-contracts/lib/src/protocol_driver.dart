import 'byte_channel.dart';
import 'protocol_session_context.dart';
import 'runtime_ports.dart';

abstract interface class ProtocolDriver {
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  );
}
