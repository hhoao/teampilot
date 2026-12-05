import 'byte_channel.dart';
import 'spawn_plan.dart';

abstract interface class ByteTransport {
  Future<ByteChannel> open(SpawnPlan plan);
}
