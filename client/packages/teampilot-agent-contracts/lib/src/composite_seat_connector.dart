import 'byte_transport.dart';
import 'protocol_driver.dart';
import 'protocol_session_context.dart';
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
    final context = ProtocolSessionContext(
      protocol: binding.protocol,
      launchPlanDigest: binding.launchPlanDigest,
      securityPolicy: binding.securityPolicy,
      nativeSession: binding.nativeSession,
    );
    try {
      return await driver.attach(channel, context);
    } on Object catch (attachError, attachStackTrace) {
      try {
        await channel.close();
      } on Object {
        // Cleanup failure must not mask the original protocol attach error.
      }
      Error.throwWithStackTrace(attachError, attachStackTrace);
    }
  }
}
