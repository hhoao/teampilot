import 'seat_binding.dart';
import 'transport_launch_spec.dart';

abstract interface class SeatLaunchSpecResolver {
  TransportLaunchSpec resolve(SeatBinding binding);
}
