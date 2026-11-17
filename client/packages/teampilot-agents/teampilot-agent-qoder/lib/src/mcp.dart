import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as mcp_api;

import 'package:teampilot_common/teampilot_common.dart';

/// Qoder global MCP config: `<configDir>/mcp.json`
/// (`{"mcpServers": {…}}`), the same shape as the project `.mcp.json`.
final class QoderMcpCapability implements McpCapability {
  const QoderMcpCapability();

  static const metadataFileName = 'mcp.json';

  @override
  Future<void> write({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  }) {
    return mergeMetadataMcpServers(
      fs: fs,
      configDir: configDir,
      metadataFileName: metadataFileName,
      servers: servers,
    );
  }

  @override
  Future<void> mergeAppCredentials({
    required AgentFileSystem fs,
    required String appConfigDir,
    required String sessionConfigDir,
    String? fallbackAppConfigDir,
  }) async {}

  @override
  Future<void> maybeRemoveStaleProjectTeammateBus({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) {
    return mcp_api.maybeRemoveStaleProjectTeammateBus(
      fs: fs,
      extraServers: extraServers,
      projectRoots: mcp_api.projectMcpRootsFromLaunch(
        workingDirectory: workingDirectory,
        additionalDirectories: additionalDirectories,
      ),
    );
  }
}
