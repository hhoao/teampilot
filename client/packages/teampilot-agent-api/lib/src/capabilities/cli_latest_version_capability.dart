import '../agent_capability.dart';
import '../installer/latest_version_source.dart';

/// Optional: the CLI knows where its vendor publishes the latest version.
abstract interface class CliLatestVersionCapability
    implements AgentCapability {
  LatestVersionSource get latestVersionSource;
}
