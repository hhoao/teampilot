import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show ApplyPlan;
import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../agent_ports.dart';

/// Machine-level MCP config file imported by the host.
class McpImportSource {
  const McpImportSource({required this.fileName, required this.sourceId});

  final String fileName;
  final String sourceId;
}

/// Plans neutral [McpServerSpec] merges into a CLI's native MCP config files.
///
/// The capability only reads the existing config to compute the merged
/// content; the host applies the returned plan to the target plane.
abstract interface class McpCapability implements AgentCapability {
  Future<ApplyPlan> planConfig({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  });

  /// Plans the app-level OAuth credential merge into the session config dir.
  ///
  /// Default: null (no-op). CLIs that store MCP OAuth tokens on disk override
  /// this. [fallbackAppConfigDir] is used when [appConfigDir] has no OAuth pool
  /// (e.g. tokens saved under the claude app defaults dir).
  Future<ApplyPlan?> planAppCredentials({
    required AgentFileSystem fs,
    required String appConfigDir,
    required String sessionConfigDir,
    String? fallbackAppConfigDir,
  }) async => null;

  /// Plans removal of stale project-scope teammate-bus MCP entries before
  /// session-scoped MCP is written.
  ///
  /// Default: no plans. CLIs that read a project `.mcp.json` override this.
  Future<List<ApplyPlan>> planStaleProjectTeammateBusRemoval({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) async => const [];
}

/// Optional machine-level MCP import sources owned by an agent package.
abstract interface class McpImportSourceCapability implements AgentCapability {
  List<McpImportSource> get importSources;
}

abstract interface class McpCredentialFallbackCapability
    implements AgentCapability {
  AgentId get agentId;
}
