import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/remote/remote_cli_readiness.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const target = RuntimeTarget(id: 'ssh:host-a', label: 'host');

  RemoteCliReadinessService build({
    required SshCommandRunner run,
    required String overridePath,
  }) {
    return RemoteCliReadinessService(
      registry: AgentCatalog.instance,
      sshClientFactory: _ThrowingSshClientFactory(),
      profileById: (id) => id == 'host-a'
          ? const SshProfile(
              id: 'host-a',
              name: 'host',
              host: 'host',
              username: 'u',
            )
          : null,
      cliPathOverride: (_, __) async => overridePath,
      setCliPathOverride: (_, __, ___) async {},
      remoteRunnerFor: (_, {required includeStderr}) => run,
    );
  }

  test('probe(includeVersion: true) returns the remote version token', () async {
    final commands = <String>[];
    final service = build(
      overridePath: '/home/u/.local/bin/grok',
      run: (command) async {
        commands.add(command);
        return const SshCommandResult(exitCode: 0, stdout: 'grok 1.0.106\n');
      },
    );

    final result = await service.probe(
      target: target,
      cli: const AgentId('grok'),
      includeVersion: true,
    );

    expect(result, isA<RemoteCliReady>());
    expect((result as RemoteCliReady).version, '1.0.106');
    expect(commands, ["'/home/u/.local/bin/grok' --version"]);
  });

  test('probe(includeVersion: true) keeps the path when --version fails', () async {
    final service = build(
      overridePath: '/home/u/.local/bin/grok',
      run: (_) async => const SshCommandResult(exitCode: 1, stdout: ''),
    );

    final result = await service.probe(
      target: target,
      cli: const AgentId('grok'),
      includeVersion: true,
    );

    expect(result, isA<RemoteCliReady>());
    expect((result as RemoteCliReady).version, isNull);
  });

  test('probe(includeVersion: false) does not run --version', () async {
    final commands = <String>[];
    final service = build(
      overridePath: '/home/u/.local/bin/grok',
      run: (command) async {
        commands.add(command);
        return const SshCommandResult(exitCode: 0, stdout: 'grok 1.0.106\n');
      },
    );

    final result = await service.probe(
      target: target,
      cli: const AgentId('grok'),
    );

    expect(commands, isEmpty);
    expect((result as RemoteCliReady).version, isNull);
  });

  test('locate(includeVersion: true) returns the path and version', () async {
    final commands = <String>[];
    final service = build(
      overridePath: '/home/u/.local/bin/grok',
      run: (command) async {
        commands.add(command);
        return const SshCommandResult(exitCode: 0, stdout: 'grok 1.0.106\n');
      },
    );

    final result = await service.locate(
      target: target,
      cli: const AgentId('grok'),
      includeVersion: true,
    );

    expect(result, isA<RemoteCliReady>());
    expect((result as RemoteCliReady).path, '/home/u/.local/bin/grok');
    expect(result.version, '1.0.106');
    expect(commands, ["'/home/u/.local/bin/grok' --version"]);
  });
}

final class _ThrowingSshClientFactory implements SshClientFactory {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
