import 'dart:convert';

import 'package:teampilot_agent_api/ports.dart';

import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../opencode_config.dart';

/// Merges MCP servers into `<configDir>/opencode.json` `mcp.servers`.
final class OpencodeMcpCapability implements McpCapability {
  const OpencodeMcpCapability();

  static const configFileName = 'opencode.json';

  @override
  Future<ApplyPlan> planConfig({
    required AgentFileSystem fs,
    required String configDir,
    required List<McpServerSpec> servers,
  }) async {
    final configPath = fs.pathContext.join(configDir, configFileName);
    final stat = await fs.stat(configPath);
    Map<String, Object?> existing;
    if (stat.isFile) {
      final text = await fs.readString(configPath);
      existing = text == null || text.trim().isEmpty
          ? <String, Object?>{}
          : (jsonDecode(text) as Map).cast<String, Object?>();
    } else {
      existing = <String, Object?>{};
    }

    final mergedServers = <String, Object?>{
      ...opencodeMcpServersOf(existing),
      ..._opencodeMcpMap(servers),
    };
    existing = withOpencodeMcpServers(existing, mergedServers);

    final plan =
        AgentConfigPlanBuilder(
          fs: fs,
          workRoot: configDir,
          operationPrefix: 'opencode-mcp',
        )..writeText(
          configPath,
          const JsonEncoder.withIndent('  ').convert(existing),
        );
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
    final oauthEntries = await _readOAuthEntries(
      store,
      appConfigDir,
      fallbackAppConfigDir: fallbackAppConfigDir,
    );
    if (oauthEntries.isEmpty) return null;

    final configPath = fs.pathContext.join(sessionConfigDir, configFileName);
    final stat = await fs.stat(configPath);
    if (!stat.isFile) return null;

    final text = await fs.readString(configPath);
    if (text == null || text.trim().isEmpty) return null;

    final existing = (jsonDecode(text) as Map).cast<String, Object?>();
    final mcp = Map<String, Object?>.of(opencodeMcpServersOf(existing));
    var changed = false;

    for (final entry in oauthEntries.values) {
      if (entry is! Map) continue;
      final oauth = entry.cast<String, Object?>();
      final serverName = oauth['serverName']?.toString().trim() ?? '';
      final accessToken = oauth['accessToken']?.toString().trim() ?? '';
      if (serverName.isEmpty || accessToken.isEmpty) continue;

      final serverEntry = mcp[serverName];
      if (serverEntry is! Map) continue;
      final remote = serverEntry.cast<String, Object?>();
      final type = remote['type']?.toString().trim().toLowerCase() ?? '';
      if (type != 'remote') continue;

      final headers = <String, String>{
        ...((remote['headers'] as Map?)?.cast<String, String>() ??
            const <String, String>{}),
      };
      headers['Authorization'] = 'Bearer $accessToken';
      remote['headers'] = headers;
      mcp[serverName] = remote;
      changed = true;
    }

    if (!changed) return null;

    final plan =
        AgentConfigPlanBuilder(
          fs: fs,
          workRoot: sessionConfigDir,
          operationPrefix: 'opencode-mcp-credentials',
        )..writeText(
          configPath,
          const JsonEncoder.withIndent(
            '  ',
          ).convert(withOpencodeMcpServers(existing, mcp)),
        );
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

Future<Map<String, Object?>> _readOAuthEntries(
  McpCredentialsStore store,
  String appConfigDir, {
  String? fallbackAppConfigDir,
}) async {
  final primary = await store.read(appConfigDir);
  final primaryOAuth =
      (primary['mcpOAuth'] as Map?)?.cast<String, Object?>() ?? const {};
  if (primaryOAuth.isNotEmpty) return primaryOAuth;

  final fallbackDir = fallbackAppConfigDir?.trim() ?? '';
  if (fallbackDir.isEmpty || fallbackDir == appConfigDir.trim()) {
    return const {};
  }
  final fallback = await store.read(fallbackDir);
  return (fallback['mcpOAuth'] as Map?)?.cast<String, Object?>() ?? const {};
}

Map<String, Object?> _opencodeMcpMap(Iterable<McpServerSpec> servers) {
  return {
    for (final server in servers)
      if (server.enabled) server.name: _opencodeEntry(server),
  };
}

Map<String, Object?> _opencodeEntry(McpServerSpec spec) => switch (spec) {
  StdioMcpServer s => {
    'type': 'local',
    'command': <String>[s.command, ...s.args],
    if (s.env.isNotEmpty) 'environment': s.env,
    'disabled': false,
  },
  RemoteMcpServer r => {
    'type': 'remote',
    'url': r.url,
    if (r.headers.isNotEmpty) 'headers': r.headers,
    'disabled': false,
  },
};
