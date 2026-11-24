import 'package:teampilot_agent_api/ports.dart';

import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

/// Merges MCP servers into `<configDir>/config.toml` `[mcp_servers.*]`.
final class CodexMcpCapability implements McpCapability {
  const CodexMcpCapability();

  static const configFileName = CodexHomeProvisioner.configFileName;

  @override
  Future<void> write({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  }) async {
    final configPath = fs.pathContext.join(configDir, configFileName);
    final stat = await fs.stat(configPath);
    final existing = stat.isFile ? await fs.readString(configPath) ?? '' : '';
    final merged = CodexTomlMerge.mergeMcpServers(existing, servers);
    if (merged.trim().isEmpty) return;
    await fs.ensureDir(configDir);
    await fs.atomicWrite(configPath, merged);
  }

  @override
  Future<void> mergeAppCredentials({
    required AgentFileSystem fs,
    required String appConfigDir,
    required String sessionConfigDir,
    String? fallbackAppConfigDir,
  }) async {
    final store = McpCredentialsStore(fs: fs);
    final serverEnvVars = await store.mergeOAuthEnvInto(
      fromConfigDir: appConfigDir,
      toConfigDir: sessionConfigDir,
      fallbackFromConfigDir: fallbackAppConfigDir,
    );
    if (serverEnvVars.isEmpty) return;

    final configPath = fs.pathContext.join(sessionConfigDir, configFileName);
    final stat = await fs.stat(configPath);
    final existing = stat.isFile ? await fs.readString(configPath) ?? '' : '';
    final merged = CodexTomlMerge.applyBearerTokenEnvVars(
      existing,
      serverEnvVars,
    );
    if (merged.trim().isEmpty) return;
    await fs.ensureDir(sessionConfigDir);
    await fs.atomicWrite(configPath, merged);
  }

  @override
  Future<void> maybeRemoveStaleProjectTeammateBus({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) async {}
}
