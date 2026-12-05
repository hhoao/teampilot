import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider/flashskyai_provider.dart';

Future<List<ApplyPlan>> _planStaleProjectTeammateBus({
  required AgentFileSystem fs,
  Map<String, Map<String, Object?>>? extraServers,
  required String workingDirectory,
  Iterable<String> additionalDirectories = const [],
}) {
  return planStaleProjectTeammateBusRemoval(
    fs: fs,
    extraServers: extraServers,
    projectRoots: projectMcpRootsFromLaunch(
      workingDirectory: workingDirectory,
      additionalDirectories: additionalDirectories,
    ),
  );
}

/// Merges MCP servers into `<configDir>/.flashskyai.json` `mcpServers`.
final class FlashskyaiMcpCapability
    implements
        McpCapability,
        McpImportSourceCapability,
        McpCredentialFallbackCapability {
  const FlashskyaiMcpCapability();

  @override
  AgentId get agentId => const AgentId('claude');

  static const metadataFileName = FlashskyaiProviderCapability.metadataFileName;

  @override
  List<McpImportSource> get importSources => const [
    McpImportSource(fileName: '.flashskyai.json', sourceId: 'flashskyai-user'),
  ];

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
      operationPrefix: 'flashskyai-mcp',
    )..writeText(fs.pathContext.join(configDir, metadataFileName), content);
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
      operationPrefix: 'flashskyai-mcp-credentials',
    )..writeText(store.credentialsPath(sessionConfigDir), content);
    return plan.build();
  }

  @override
  Future<List<ApplyPlan>> planStaleProjectTeammateBusRemoval({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) {
    return _planStaleProjectTeammateBus(
      fs: fs,
      extraServers: extraServers,
      workingDirectory: workingDirectory,
      additionalDirectories: additionalDirectories,
    );
  }
}
