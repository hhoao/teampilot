import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:http/testing.dart';
import 'package:teampilot/models/mcp_server.dart';
import 'package:teampilot/services/host/claude_code_mcp_oauth_policy.dart';
import 'package:teampilot/services/mcp/mcp_oauth_discovery.dart';
import 'package:teampilot/services/mcp/mcp_oauth_flow.dart';
import 'package:teampilot/services/mcp/mcp_oauth_service.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../support/post_frame_test_harness.dart';

class _CustomOAuthPolicy implements McpOAuthPolicy {
  const _CustomOAuthPolicy();

  @override
  String get clientMetadataUrl => 'https://example.test/client-metadata';

  @override
  String credentialConfigDir(AgentHomeStorage storage) =>
      '${storage.rootPath}/custom-oauth';
}

class _FakeOAuthDiscovery extends McpOAuthDiscovery {
  @override
  Future<McpOAuthServerInfo> discoverServerInfo(
    String serverUrl, {
    Uri? resourceMetadataUrl,
  }) async {
    return const McpOAuthServerInfo(
      authorizationServerUrl: 'https://auth.test',
      authorizationServerMetadata: {
        'authorization_endpoint': 'https://auth.test/authorize',
        'token_endpoint': 'https://auth.test/token',
        'client_id_metadata_document_supported': true,
      },
    );
  }
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  test('host policy owns the Claude Code OAuth identity and directory', () {
    const policy = ClaudeCodeMcpOAuthPolicy();

    expect(
      policy.clientMetadataUrl,
      'https://claude.ai/oauth/claude-code-client-metadata',
    );
    expect(
      policy.credentialConfigDir(testHomeStorage),
      p.join(testHomeStorage.rootPath, 'cli-defaults', 'claude'),
    );
  });

  test(
    'authenticate uses the injected client identity and directory',
    () async {
      const policy = _CustomOAuthPolicy();
      final credentials = McpCredentialsStore(fs: testHomeStorage.fs);
      final flow = McpOAuthFlow(
        storage: testHomeStorage,
        policy: policy,
        credentialsStore: credentials,
        discovery: _FakeOAuthDiscovery(),
        httpClient: MockClient(
          (_) async => http.Response('{"access_token":"token"}', 200),
        ),
      );
      const serverConfig = {'type': 'http', 'url': 'https://example.test/mcp'};
      Uri? authorizationUrl;

      final result = await flow.authenticate(
        serverName: 'remote',
        serverConfig: serverConfig,
        useLocalCallback: false,
        onAuthorizationUrl: (url) => authorizationUrl = url,
        waitForManualCallback: () async {
          final state = authorizationUrl!.queryParameters['state']!;
          return Uri.parse(
            'http://localhost:3118/callback',
          ).replace(queryParameters: {'code': 'code', 'state': state});
        },
      );

      expect(result.configDir, '${testHomeStorage.rootPath}/custom-oauth');
      final data = await credentials.read(result.configDir);
      final entry = credentials.oauthEntry(
        data,
        mcpOAuthServerKey('remote', serverConfig),
      );
      expect(entry?['clientId'], policy.clientMetadataUrl);
      expect(entry?['accessToken'], 'token');
    },
  );

  test('loadStatuses reads the injected credential directory', () async {
    const policy = _CustomOAuthPolicy();
    final service = McpOAuthService(storage: testHomeStorage, policy: policy);
    final credentials = McpCredentialsStore(fs: testHomeStorage.fs);
    const remote = McpServer(
      id: 'remote',
      name: 'remote',
      server: {'type': 'http', 'url': 'https://example.test/mcp'},
    );
    const stdio = McpServer(
      id: 'stdio',
      name: 'stdio',
      server: {'type': 'stdio', 'command': 'npx'},
    );
    const smithery = McpServer(
      id: 'smithery',
      name: 'smithery',
      server: {
        'type': 'http',
        'url': 'https://server.smithery.ai/@example/mcp',
      },
    );

    await credentials.saveOAuthTokens(
      configDir: service.configDir,
      serverName: remote.configKey,
      serverConfig: remote.server,
      accessToken: 'token',
      expiresAtMs: 1,
    );

    expect(await service.loadStatuses([remote, stdio, smithery]), {
      'remote': true,
    });
  });
}
