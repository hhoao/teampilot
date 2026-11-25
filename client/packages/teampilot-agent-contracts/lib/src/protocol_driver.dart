import 'byte_channel.dart';
import 'runtime_ports.dart';
import 'seat_binding.dart';

abstract interface class ProtocolDriver {
  Future<SeatChannel> attach(ByteChannel channel, SeatBinding binding);
}
