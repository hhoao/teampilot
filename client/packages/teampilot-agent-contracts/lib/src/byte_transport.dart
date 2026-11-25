import 'byte_channel.dart';
import 'transport_launch_spec.dart';

abstract interface class ByteTransport {
  Future<ByteChannel> open(TransportLaunchSpec spec);
}
