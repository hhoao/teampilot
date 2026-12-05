import '../agent_capability.dart';
import 'headless_launch_context.dart';

/// A headless launch capability that validates semantic inputs without
/// contributing argv. Config-backed policies use this boundary.
abstract interface class CliHeadlessLaunchConstraint
    implements AgentCapability {
  void validateHeadlessLaunch(HeadlessLaunchContext context);
}
