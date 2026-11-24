import 'package:teampilot_agent_api/ports.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider/flashskyai_provider.dart';

Future<void> _removeStaleProjectTeammateBus({
  required AgentFileSystem fs,
  Map<String, Map<String, Object?>>? extraServers,
  required String workingDirectory,
  Iterable<String> additionalDirectories = const [],
}) {
  return maybeRemoveStaleProjectTeammateBus(
    fs: fs,
    extraServers: extraServers,
    projectRoots: projectMcpRootsFromLaunch(
      workingDirectory: workingDirectory,
      additionalDirectories: additionalDirectories,
    ),
  );
}

/// Merges MCP servers into `<configDir>/.flashskyai.json` `mcpServers`.
final class FlashskyaiMcpCapability implements McpCapability {
  const FlashskyaiMcpCapability();

  static const metadataFileName = FlashskyaiProviderCapability.metadataFileName;

  @override
  Future<void> write({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  }) async {
    await mergeMetadataMcpServers(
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
  }) async {
    await McpCredentialsStore(fs: fs).mergeInto(
      fromConfigDir: appConfigDir,
      toConfigDir: sessionConfigDir,
      fallbackFromConfigDir: fallbackAppConfigDir,
    );
  }

  @override
  Future<void> maybeRemoveStaleProjectTeammateBus({
    required AgentFileSystem fs,
    Map<String, Map<String, Object?>>? extraServers,
    required String workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) {
    return _removeStaleProjectTeammateBus(
      fs: fs,
      extraServers: extraServers,
      workingDirectory: workingDirectory,
      additionalDirectories: additionalDirectories,
    );
  }
}
