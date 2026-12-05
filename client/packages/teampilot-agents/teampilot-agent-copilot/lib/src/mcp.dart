import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as mcp_api;
import 'package:teampilot_common/teampilot_common.dart';

/// User-level Copilot MCP config: `<COPILOT_HOME>/mcp-config.json`.
///
/// The file is `{ "mcpServers": { name: { command, args, env, tools } } }`.
/// Project `.mcp.json` and `.github/mcp.json` stay the CLI's own precedence
/// and are not rewritten here.
final class CopilotMcpCapability implements McpCapability {
  const CopilotMcpCapability();

  static const metadataFileName = 'mcp-config.json';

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
      operationPrefix: 'copilot-mcp',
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
