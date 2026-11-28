import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/io/local_filesystem.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mcp_creds_');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('saves and reads oauth tokens in claude credentials shape', () async {
    final store = McpCredentialsStore(fs: LocalFilesystem());
    final configDir = root.path;
    const serverName = 'Context7';
    final serverConfig = {
      'type': 'http',
      'url': 'https://context7-mcp--upstash.run.tools',
    };

    await store.saveOAuthTokens(
      configDir: configDir,
      serverName: serverName,
      serverConfig: serverConfig,
      accessToken: 'access-xyz',
      refreshToken: 'refresh-abc',
      expiresAtMs: 1_700_000_000_000,
      scope: 'mcp',
    );

    final data = await store.read(configDir);
    expect(store.hasAccessToken(data, serverName, serverConfig), isTrue);

    final file = File('${root.path}/.credentials.json');
    final parsed = jsonDecode(await file.readAsString()) as Map;
    final key = mcpOAuthServerKey(serverName, serverConfig);
    final entry = (parsed['mcpOAuth'] as Map)[key] as Map;
    expect(entry['accessToken'], 'access-xyz');
    expect(entry['refreshToken'], 'refresh-abc');
    expect(entry['serverName'], serverName);
  });

  test(
    'mergedCredentialsContent merges mcpOAuth for member config dir',
    () async {
      final store = McpCredentialsStore(fs: LocalFilesystem());
      final appDir = Directory('${root.path}/app')..createSync();
      final memberDir = Directory('${root.path}/member')..createSync();

      await store.saveOAuthTokens(
        configDir: appDir.path,
        serverName: 'srv',
        serverConfig: const {'type': 'http', 'url': 'https://a.test'},
        accessToken: 'tok',
        expiresAtMs: 1,
      );

      final content = await store.mergedCredentialsContent(
        fromConfigDir: appDir.path,
        toConfigDir: memberDir.path,
      );

      final member = (jsonDecode(content!) as Map).cast<String, Object?>();
      expect(
        store.hasAccessToken(member, 'srv', const {
          'type': 'http',
          'url': 'https://a.test',
        }),
        isTrue,
      );
    },
  );

  test(
    'mergedOAuthEnvContent yields bearer env vars for codex indirection',
    () async {
      final store = McpCredentialsStore(fs: LocalFilesystem());
      final appDir = Directory('${root.path}/app')..createSync();
      final sessionDir = Directory('${root.path}/session')..createSync();

      await store.saveOAuthTokens(
        configDir: appDir.path,
        serverName: 'Context7',
        serverConfig: const {
          'type': 'http',
          'url': 'https://context7-mcp--upstash.run.tools',
        },
        accessToken: 'access-xyz',
        expiresAtMs: 1,
      );

      final merged = await store.mergedOAuthEnvContent(
        fromConfigDir: appDir.path,
        toConfigDir: sessionDir.path,
      );

      expect(merged!.serverEnvVars, {
        'Context7': McpCredentialsStore.bearerTokenEnvVarName('Context7'),
      });
      final env = (jsonDecode(merged.content) as Map).cast<String, String>();
      expect(
        env[McpCredentialsStore.bearerTokenEnvVarName('Context7')],
        'access-xyz',
      );
    },
  );
}
