import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Antigravity global MCP config: `<configDir>/mcp_config.json`
/// (`{"mcpServers": {…}}`), merged so unrelated top-level keys survive.
final class AntigravityMcpCapability implements McpCapability {
  const AntigravityMcpCapability();

  static const metadataFileName = 'mcp_config.json';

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
      operationPrefix: 'antigravity-mcp',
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

  /// Antigravity reads only the global `mcp_config.json`, so there is no
  /// project-scoped teammate-bus entry to remove.
  @override
  Future<List<ApplyPlan>> planStaleProjectTeammateBusRemoval({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) async => const [];
}
