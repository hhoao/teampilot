import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/remote/remember_remote_cli_path.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('persists newly resolved path', () async {
    final writes = <(String, String, String)>[];
    await rememberRemoteCliPathIfNeeded(
      targetId: 'ssh:work',
      cli: const AgentId('claude'),
      resolvedPath: '/home/dev/.local/bin/claude',
      readCliPathOverride: (_, __) async => null,
      writeCliPathOverride: (targetId, cliValue, path) async {
        writes.add((targetId, cliValue, path));
      },
    );
    expect(writes, [('ssh:work', 'claude', '/home/dev/.local/bin/claude')]);
  });

  test('skips write when path matches stored override', () async {
    var writeCount = 0;
    await rememberRemoteCliPathIfNeeded(
      targetId: 'ssh:work',
      cli: const AgentId('claude'),
      resolvedPath: '/custom/claude',
      readCliPathOverride: (_, __) async => '/custom/claude',
      writeCliPathOverride: (_, __, ___) async => writeCount++,
    );
    expect(writeCount, 0);
  });

  test('ignores empty resolved path', () async {
    var writeCount = 0;
    await rememberRemoteCliPathIfNeeded(
      targetId: 'ssh:work',
      cli: const AgentId('claude'),
      resolvedPath: '  ',
      readCliPathOverride: (_, __) async => null,
      writeCliPathOverride: (_, __, ___) async => writeCount++,
    );
    expect(writeCount, 0);
  });

  test('persists a resolved ACP adapter path', () async {
    final writes = <(String, String, String)>[];
    await rememberRemoteAcpAdapterPathIfNeeded(
      targetId: 'ssh:work',
      cli: const AgentId('claude'),
      resolvedPath: '/home/dev/.local/bin/claude-agent-acp',
      readAcpAdapterPathOverride: (_, __) async => null,
      writeAcpAdapterPathOverride: (targetId, cliValue, path) async {
        writes.add((targetId, cliValue, path));
      },
    );
    expect(writes, [
      ('ssh:work', 'claude', '/home/dev/.local/bin/claude-agent-acp'),
    ]);
  });

  test('skips a resolved ACP adapter path that is empty', () async {
    var writeCount = 0;
    await rememberRemoteAcpAdapterPathIfNeeded(
      targetId: 'ssh:work',
      cli: const AgentId('claude'),
      resolvedPath: '  ',
      readAcpAdapterPathOverride: (_, __) async => null,
      writeAcpAdapterPathOverride: (_, __, ___) async => writeCount++,
    );
    expect(writeCount, 0);
  });
}
