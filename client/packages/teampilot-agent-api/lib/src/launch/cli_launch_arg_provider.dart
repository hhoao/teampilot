import '../agent_capability.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'cli_launch_context.dart';

/// Capability that contributes semantic fragments to a CLI launch argv.
abstract interface class CliLaunchArgProvider implements AgentCapability {
  Iterable<CliLaunchArgContribution> buildLaunchArgs(CliLaunchContext context);
}
