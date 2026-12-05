import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:toml/toml.dart';

import '../../../support/config_plan_test_support.dart';
import '../../../support/in_memory_filesystem.dart';

void main() {
  test('merges server tables without clobbering unrelated config', () async {
    final fs = InMemoryFilesystem();
    await fs.atomicWrite(
      '/cfg/config.toml',
      '[models]\ndefault = "grok-4.6"\n\n'
          '[mcp_servers.keep]\ncommand = "keep"\n',
    );

    await applyMcpConfig(
      const GrokMcpCapability(),
      fs: fs,
      configDir: '/cfg',
      servers: const [
        StdioMcpServer(
          name: 'bus',
          command: 'npx',
          args: ['teampilot-bus'],
          env: {'TOKEN': 'x'},
        ),
        RemoteMcpServer(name: 'remote', url: 'https://example.test/mcp'),
        RemoteMcpServer(
          name: 'auth',
          url: 'https://example.test/auth',
          bearerTokenEnvVar: 'TOKEN',
        ),
      ],
    );

    final map = TomlDocument.parse(
      (await fs.readString('/cfg/config.toml'))!,
    ).toMap();
    expect((map['models'] as Map)['default'], 'grok-4.6');
    final servers = map['mcp_servers'] as Map;
    expect((servers['keep'] as Map)['command'], 'keep');
    expect((servers['bus'] as Map)['command'], 'npx');
    expect((servers['bus'] as Map)['args'], ['teampilot-bus']);
    expect((servers['remote'] as Map)['url'], 'https://example.test/mcp');
    expect((servers['auth'] as Map)['headers'], {
      'Authorization': r'Bearer ${TOKEN}',
    });
  });
}
