import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/cli/cli_installer_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  test(
    'install runs npm for the adapter; locate misses before and hits after',
    () async {
      final commands = <String>[];
      var installed = false;
      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        isWindowsOverride: false,
        localRunner: (command) async {
          final line = command.commandLine;
          commands.add(line);
          if (line == 'which npm') {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/usr/bin/npm\n',
            );
          }
          if (line.contains('npm install -g') &&
              line.contains('@agentclientprotocol/claude-agent-acp')) {
            installed = true;
            return const CliInstallerCommandResult(exitCode: 0);
          }
          if (line == 'which claude-agent-acp') {
            return installed
                ? const CliInstallerCommandResult(
                    exitCode: 0,
                    stdout: '/home/u/.local/bin/claude-agent-acp\n',
                  )
                : const CliInstallerCommandResult(exitCode: 1);
          }
          return const CliInstallerCommandResult(exitCode: 127);
        },
      );

      final result = await installer.installAdapter(
        installer: const ClaudeAcpAdapterInstaller(),
        mode: CliInstallMode.local,
      );

      expect(result.success, isTrue);
      expect(result.executablePath, '/home/u/.local/bin/claude-agent-acp');
      expect(installed, isTrue);
      expect(
        commands.any((c) => c.contains('@anthropic-ai/claude-code')),
        isFalse,
      );
    },
  );
}
