import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'package:teampilot_common/teampilot_common.dart';

/// Writes `<cursorConfigDir>/mcp.json` with Claude-shaped `mcpServers`.
final class CursorMcpCapability implements McpCapability {
  const CursorMcpCapability();

  static const mcpFileName = 'mcp.json';

  @override
  Future<ApplyPlan> planConfig({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  }) async {
    final mcpPath = fs.pathContext.join(configDir, mcpFileName);
    final stat = await fs.stat(mcpPath);
    Map<String, Object?> existing;
    if (stat.isFile) {
      final text = await fs.readString(mcpPath);
      existing = text == null || text.trim().isEmpty
          ? <String, Object?>{}
          : (jsonDecode(text) as Map).cast<String, Object?>();
    } else {
      existing = <String, Object?>{};
    }

    final mergedMcp = <String, Object?>{
      ...((existing['mcpServers'] as Map?)?.cast<String, Object?>() ??
          const <String, Object?>{}),
      ...ClaudeShapeMcpJson.mcpServersMap(servers),
    };
    existing['mcpServers'] = mergedMcp;

    final plan = AgentConfigPlanBuilder(
      fs: fs,
      workRoot: configDir,
      operationPrefix: 'cursor-mcp',
    )..writeText(mcpPath, const JsonEncoder.withIndent('  ').convert(existing));
    return plan.build();
  }

  @override
  Future<ApplyPlan?> planAppCredentials({
    required AgentFileSystem fs,
    required String appConfigDir,
    required String sessionConfigDir,
    String? fallbackAppConfigDir,
  }) async {
    final store = McpCredentialsStore(fs: fs);
    final content = await store.mergedCredentialsContent(
      fromConfigDir: appConfigDir,
      toConfigDir: sessionConfigDir,
      fallbackFromConfigDir: fallbackAppConfigDir,
    );
    if (content == null) return null;
    final plan = AgentConfigPlanBuilder(
      fs: fs,
      workRoot: sessionConfigDir,
      operationPrefix: 'cursor-mcp-credentials',
    )..writeText(store.credentialsPath(sessionConfigDir), content);
    return plan.build();
  }

  @override
  Future<List<ApplyPlan>> planStaleProjectTeammateBusRemoval({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) async => const [];
}
