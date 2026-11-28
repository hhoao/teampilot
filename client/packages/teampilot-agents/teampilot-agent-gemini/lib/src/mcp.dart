import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Gemini MCP: minimal for this phase — no session-scoped MCP writes (gemini
/// sessions are ACP-driven; native MCP assembly is revisited in Task 8+).
final class GeminiMcpCapability implements McpCapability {
  const GeminiMcpCapability();

  @override
  Future<ApplyPlan> planConfig({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  }) async => AgentConfigPlanBuilder(
    fs: fs,
    workRoot: configDir,
    operationPrefix: 'gemini-mcp',
  ).build();

  @override
  Future<ApplyPlan?> planAppCredentials({
    required AgentFileSystem fs,
    required String appConfigDir,
    required String sessionConfigDir,
    String? fallbackAppConfigDir,
  }) async => null;

  /// No-op for the same reason as [write]: gemini writes no MCP config in this
  /// phase, so there is never a stale project-scoped teammate-bus entry to
  /// remove.
  @override
  Future<List<ApplyPlan>> planStaleProjectTeammateBusRemoval({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) async => const [];
}
