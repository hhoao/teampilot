import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../agent_ports.dart';

/// Writes neutral [McpServerSpec] lists into a CLI's native MCP config files.
abstract interface class McpCapability implements AgentCapability {
  Future<void> write({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  });

  /// Merges app-level OAuth credential entries into the session config dir.
  ///
  /// Default: no-op. CLIs that store MCP OAuth tokens on disk override this.
  /// [fallbackAppConfigDir] is used when [appConfigDir] has no OAuth pool (e.g.
  /// tokens saved under the claude app defaults dir).
  Future<void> mergeAppCredentials({
    required AgentFileSystem fs,
    required String appConfigDir,
    required String sessionConfigDir,
    String? fallbackAppConfigDir,
  }) async {}

  /// Drops stale project-scope teammate-bus MCP entries before session-scoped
  /// MCP is written. Default: no-op. CLIs that read a project `.mcp.json`
  /// override this.
  Future<void> maybeRemoveStaleProjectTeammateBus({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) async {}
}
