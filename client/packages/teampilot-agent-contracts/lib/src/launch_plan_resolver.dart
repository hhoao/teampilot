import 'launch_plan.dart';
import 'seat_binding.dart';

abstract interface class LaunchPlanResolver {
  LaunchPlan resolve(SeatBinding binding);
}
