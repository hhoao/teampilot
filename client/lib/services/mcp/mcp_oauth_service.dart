import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../models/mcp_server.dart';
import '../storage/home_storage.dart';
import 'mcp_oauth_flow.dart';
import 'smithery_mcp_auth.dart';

/// Shared OAuth identity, credential placement, and flow factory.
class McpOAuthService {
  McpOAuthService({
    required HomeStorage storage,
    required McpOAuthPolicy policy,
    McpCredentialsStore? credentials,
  }) : _storage = storage,
       _policy = policy,
       _credentials = credentials ?? McpCredentialsStore(fs: storage.fs);

  final HomeStorage _storage;
  final McpOAuthPolicy _policy;
  final McpCredentialsStore _credentials;

  String get configDir => _policy.credentialConfigDir(_storage);

  McpOAuthFlow createFlow() => McpOAuthFlow(
    storage: _storage,
    policy: _policy,
    credentialsStore: _credentials,
  );

  Future<Map<String, bool>> loadStatuses(Iterable<McpServer> servers) async {
    final oauthServers = servers.where(mcpServerShowsOAuthConnect).toList();
    if (oauthServers.isEmpty) return const {};
    final data = await _credentials.read(configDir);
    return {
      for (final server in oauthServers)
        server.id: _credentials.hasAccessToken(
          data,
          server.configKey,
          server.server,
        ),
    };
  }
}

bool mcpServerShowsOAuthConnect(McpServer server) {
  if (!mcpServerNeedsOAuthConnect(server.server)) return false;
  return !SmitheryMcpAuth.shouldApplyCatalogBearer(server.server);
}
