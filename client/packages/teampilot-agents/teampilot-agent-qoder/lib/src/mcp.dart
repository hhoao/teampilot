import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as mcp_api;

import 'package:teampilot_common/teampilot_common.dart';

/// Qoder global MCP config: `<configDir>/mcp.json`
/// (`{"mcpServers": {…}}`), the same shape as the project `.mcp.json`.
final class QoderMcpCapability implements McpCapability {
  const QoderMcpCapability();

  static const metadataFileName = 'mcp.json';

  @override
  Future<ApplyPlan> planConfig({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  }) async {
    final content = await mergedMetadataMcpContent(
      fs: fs,
      configDir: configDir,
      metadataFileName: metadataFileName,
      servers: servers,
    );
    final plan = AgentConfigPlanBuilder(
      fs: fs,
      workRoot: configDir,
      operationPrefix: 'qoder-mcp',
    )..writeText(fs.pathContext.join(configDir, metadataFileName), content);
    return plan.build();
  }

  @override
  Future<ApplyPlan?> planAppCredentials({
    required AgentFileSystem fs,
    required String appConfigDir,
    required String sessionConfigDir,
    String? fallbackAppConfigDir,
  }) async => null;

  @override
  Future<List<ApplyPlan>> planStaleProjectTeammateBusRemoval({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) {
    return mcp_api.planStaleProjectTeammateBusRemoval(
      fs: fs,
      extraServers: extraServers,
      projectRoots: mcp_api.projectMcpRootsFromLaunch(
        workingDirectory: workingDirectory,
        additionalDirectories: additionalDirectories,
      ),
    );
  }
}
