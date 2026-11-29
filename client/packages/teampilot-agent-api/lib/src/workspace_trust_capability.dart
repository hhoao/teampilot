import 'agent_capability.dart';
import 'agent_ports.dart';
import 'provider/agent_profile_infrastructure.dart';

/// Pre-trusts workspace directories in a CLI's native configuration.
abstract interface class WorkspaceTrustCapability implements AgentCapability {
  Future<void> provisionWorkspace(WorkspaceTrustContext context);
}

/// Neutral inputs for workspace-level trust provisioning.
final class WorkspaceTrustContext {
  const WorkspaceTrustContext({
    required this.fs,
    required this.configRoot,
    required this.directories,
    required this.usesPosixPaths,
    required this.profileInfrastructure,
  });

  final AgentWritableFileSystem fs;

  /// The CLI's workspace config directory, resolved by the host layout.
  final String configRoot;
  final Iterable<String> directories;
  final bool usesPosixPaths;
  final AgentProfileInfrastructure profileInfrastructure;
}
