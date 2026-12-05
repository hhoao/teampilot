import 'package:teampilot_agent_api/ports.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider/codex_home_provisioner.dart';
import 'toml_merge.dart';

/// Merges MCP servers into `<configDir>/config.toml` `[mcp_servers.*]`.
final class CodexMcpCapability
    implements McpCapability, McpCredentialFallbackCapability {
  const CodexMcpCapability();

  @override
  AgentId get agentId => const AgentId('claude');

  static const configFileName = CodexHomeProvisioner.configFileName;

  @override
  Future<ApplyPlan> planConfig({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  }) async {
    final configPath = fs.pathContext.join(configDir, configFileName);
    final stat = await fs.stat(configPath);
    final existing = stat.isFile ? await fs.readString(configPath) ?? '' : '';
    final merged = CodexTomlMerge.mergeMcpServers(existing, servers);
    final plan = AgentConfigPlanBuilder(
      fs: fs,
      workRoot: configDir,
      operationPrefix: 'codex-mcp',
    );
    if (merged.trim().isNotEmpty) plan.writeText(configPath, merged);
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
    final merge = await store.mergedOAuthEnvContent(
      fromConfigDir: appConfigDir,
      toConfigDir: sessionConfigDir,
      fallbackFromConfigDir: fallbackAppConfigDir,
    );
    if (merge == null) return null;

    final configPath = fs.pathContext.join(sessionConfigDir, configFileName);
    final stat = await fs.stat(configPath);
    final existing = stat.isFile ? await fs.readString(configPath) ?? '' : '';
    final merged = CodexTomlMerge.applyBearerTokenEnvVars(
      existing,
      merge.serverEnvVars,
    );
    final builder = AgentConfigPlanBuilder(
      fs: fs,
      workRoot: sessionConfigDir,
      operationPrefix: 'codex-mcp-credentials',
    );
    builder.writeText(store.oauthEnvPath(sessionConfigDir), merge.content);
    if (merged.trim().isNotEmpty) builder.writeText(configPath, merged);
    return builder.build();
  }

  @override
  Future<List<ApplyPlan>> planStaleProjectTeammateBusRemoval({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) async => const [];
}
