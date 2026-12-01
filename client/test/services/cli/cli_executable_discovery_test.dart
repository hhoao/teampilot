import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/cli_executable_discovery.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('locateLocal discovers each launchable CLI independently', () async {
    final discovery = CliExecutableDiscovery(registry: AgentCatalog.instance);
    final located = await discovery.locateLocal(
      runner:
          (
            executable,
            arguments, {
            environment,
            stdoutEncoding,
            stderrEncoding,
          }) async {
            if (executable == 'which' || executable == 'where') {
              return ProcessResult(
                0,
                0,
                '/usr/local/bin/${arguments.single}\n',
                '',
              );
            }
            return ProcessResult(1, 1, '', '');
          },
    );

    expect(located[const AgentId('claude')], '/usr/local/bin/claude');
    expect(located[const AgentId('flashskyai')], '/usr/local/bin/flashskyai');
    expect(located[const AgentId('codex')], '/usr/local/bin/codex');
    expect(located[const AgentId('opencode')], '/usr/local/bin/opencode');
    expect(located[const AgentId('cursor')], '/usr/local/bin/cursor-agent');
  });

  test('locateLocal can skip login-shell fallback', () async {
    final discovery = CliExecutableDiscovery(registry: AgentCatalog.instance);
    final commands = <(String, List<String>)>[];
    await discovery.locateLocal(
      includeShellFallback: false,
      runner:
          (
            executable,
            arguments, {
            environment,
            stdoutEncoding,
            stderrEncoding,
          }) async {
            commands.add((executable, List<String>.from(arguments)));
            return ProcessResult(1, 1, '', '');
          },
    );

    expect(commands.any((c) => c.$1 == 'bash' || c.$1 == 'zsh'), isFalse);
  });

  test('locateLocalByName honours the CLI-owned locator before PATH', () async {
    final discovery = CliExecutableDiscovery(registry: AgentCatalog.instance);
    final path = await discovery.locateLocalByName(
      'opencode',
      includeShellFallback: false,
      runner:
          (
            executable,
            arguments, {
            environment,
            stdoutEncoding,
            stderrEncoding,
          }) async {
            final line = [
              executable,
              ...arguments,
            ].join(' ').replaceAll('\\', '/');
            if (line.contains('.opencode/bin/opencode')) {
              return ProcessResult(
                0,
                0,
                '/home/alice/.opencode/bin/opencode\n',
                '',
              );
            }
            return ProcessResult(1, 1, '', '');
          },
    );

    expect(path, '/home/alice/.opencode/bin/opencode');
  });

  test(
    'locateLocalByName falls through to PATH for a name no CLI owns',
    () async {
      final discovery = CliExecutableDiscovery(registry: AgentCatalog.instance);
      final commands = <String>[];
      final path = await discovery.locateLocalByName(
        'node',
        includeShellFallback: false,
        runner:
            (
              executable,
              arguments, {
              environment,
              stdoutEncoding,
              stderrEncoding,
            }) async {
              commands.add(executable);
              return ProcessResult(0, 0, '/opt/node/bin/node\n', '');
            },
      );

      expect(path, '/opt/node/bin/node');
      expect(commands, [
        isIn(['which', 'where']),
      ]);
    },
  );

  test('locateRemote probes each CLI over the injected runner', () async {
    final discovery = CliExecutableDiscovery(registry: AgentCatalog.instance);
    final commands = <String>[];
    final located = await discovery.locateRemote(
      run: (command) async {
        commands.add(command);
        if (command.contains('claude')) {
          return const SshCommandResult(
            exitCode: 0,
            stdout: '/remote/bin/claude\n',
          );
        }
        return const SshCommandResult(exitCode: 1, stdout: '');
      },
    );

    expect(located, {const AgentId('claude'): '/remote/bin/claude'});
    expect(commands.any((command) => command.contains('claude')), isTrue);
  });

  test('locateRemoteCli resolves a single CLI', () async {
    final discovery = CliExecutableDiscovery(registry: AgentCatalog.instance);
    final located = await discovery.locateRemoteCli(
      cli: const AgentId('claude'),
      run: (_) async =>
          const SshCommandResult(exitCode: 0, stdout: '/remote/bin/claude\n'),
    );

    expect(located, '/remote/bin/claude');
  });

  test('locateLocalCli returns path for one CLI', () async {
    final discovery = CliExecutableDiscovery(registry: AgentCatalog.instance);
    final path = await discovery.locateLocalCli(
      const AgentId('claude'),
      runner:
          (
            executable,
            arguments, {
            environment,
            stdoutEncoding,
            stderrEncoding,
          }) async {
            if (executable == 'which' || executable == 'where') {
              return ProcessResult(0, 0, '/opt/bin/${arguments.single}\n', '');
            }
            return ProcessResult(1, 1, '', '');
          },
    );
    expect(path, '/opt/bin/claude');
  });

  test('locateLocalCli prefers OpenCode official ~/.opencode/bin', () async {
    final discovery = CliExecutableDiscovery(registry: AgentCatalog.instance);
    final path = await discovery.locateLocalCli(
      const AgentId('opencode'),
      includeShellFallback: false,
      runner:
          (
            executable,
            arguments, {
            environment,
            stdoutEncoding,
            stderrEncoding,
          }) async {
            final line = [
              executable,
              ...arguments,
            ].join(' ').replaceAll('\\', '/');
            if (line.contains('.opencode/bin/opencode')) {
              return ProcessResult(
                0,
                0,
                '/home/alice/.opencode/bin/opencode\n',
                '',
              );
            }
            if (executable == 'which' || executable == 'where') {
              return ProcessResult(
                0,
                0,
                '/home/alice/.local/bin/${arguments.single}\n',
                '',
              );
            }
            return ProcessResult(1, 1, '', '');
          },
    );
    expect(path, '/home/alice/.opencode/bin/opencode');
  });

  test('locateLocalCli returns null when missing', () async {
    final discovery = CliExecutableDiscovery(registry: AgentCatalog.instance);
    final path = await discovery.locateLocalCli(
      const AgentId('codex'),
      includeShellFallback: false,
      runner:
          (
            executable,
            arguments, {
            environment,
            stdoutEncoding,
            stderrEncoding,
          }) async {
            return ProcessResult(1, 1, '', '');
          },
    );
    expect(path, isNull);
  });
}
