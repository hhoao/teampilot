import 'byte_transport.dart';
import 'protocol_driver.dart';
import 'runtime_ports.dart';
import 'seat_binding.dart';
import 'seat_launch_spec_resolver.dart';

final class CompositeSeatConnector implements SeatConnector {
  CompositeSeatConnector({
    required this.transport,
    required this.driver,
    required this.launchSpecResolver,
  });

  final ByteTransport transport;
  final ProtocolDriver driver;
  final SeatLaunchSpecResolver launchSpecResolver;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async {
    final spec = launchSpecResolver.resolve(binding);
    final channel = await transport.open(spec);
    try {
      return await driver.attach(channel, binding);
    } on Object {
      await channel.close();
      rethrow;
    }
  }
}
