import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/cli/cli_installer_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

bool _isClaudeNpmInstall(String line) =>
    line.contains('npm install -g') &&
    line.contains('@anthropic-ai/claude-code');

bool _isCodexNpmInstall(String line) =>
    line.contains('npm install -g') && line.contains('@openai/codex');

bool _isRemoteClaudeLocate(String line) =>
    line.startsWith('sh -c') && line.contains('command -v claude');

bool _isNpmVersionProbe(String line) =>
    line.startsWith('sh -c') &&
    line.contains('--version') &&
    !line.contains('is_termux=0');

bool _isTermuxProbe(String line) =>
    line.startsWith('sh -c') &&
    line.contains('is_termux=0') &&
    line.contains('TERMUX=1') &&
    line.contains('TERMUX=0');

bool _isGlibcProbe(String line) =>
    line.startsWith('sh -c') &&
    line.contains('ldd --version') &&
    line.contains('GLIBC=');

bool _isPrefixAwareNpmLocate(String line) =>
    line.startsWith('sh -c') &&
    line.contains('export PATH=') &&
    line.contains('command -v npm') &&
    !line.contains('nodejs.org/dist/');

CliInstallerCommandResult _termuxProbeNotTermux() =>
    const CliInstallerCommandResult(exitCode: 0, stdout: 'TERMUX=0\n');

void main() {
  test('preferred node path supplies sibling npm before PATH probe', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: false,
      preferredNodePath: () => '/opt/node/bin/node',
      localRunner: (command) async {
        commands.add(command.commandLine);
        if (command.commandLine == 'which /opt/node/bin/npm') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/opt/node/bin/npm\n',
          );
        }
        if (command.commandLine == 'which npm') {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (_isClaudeNpmInstall(command.commandLine) &&
            command.commandLine.contains('/opt/node/bin/npm')) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine == 'which claude') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/usr/local/bin/claude\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.local,
    );

    expect(result.success, isTrue);
    expect(result.executablePath, '/usr/local/bin/claude');
    expect(commands.length, 3);
    expect(commands[0], 'which /opt/node/bin/npm');
    expect(_isClaudeNpmInstall(commands[1]), isTrue);
    expect(commands[1], contains('/opt/node/bin/npm'));
    expect(commands[2], 'which claude');
    expect(commands.any((line) => line == 'which npm'), isFalse);
  });

  test('falls back to PATH npm when preferred node unset', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: false,
      preferredNodePath: null,
      localRunner: (command) async {
        commands.add(command.commandLine);
        if (command.commandLine == 'which npm') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/usr/bin/npm\n',
          );
        }
        if (_isClaudeNpmInstall(command.commandLine) &&
            command.commandLine.contains('/usr/bin/npm')) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine == 'which claude') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/usr/local/bin/claude\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.local,
    );

    expect(result.success, isTrue);
    expect(result.executablePath, '/usr/local/bin/claude');
    expect(commands[0], 'which npm');
    expect(_isClaudeNpmInstall(commands[1]), isTrue);
    expect(commands[2], 'which claude');
  });

  test(
    'installs Claude Code locally with npm and resolves the executable',
    () async {
      final commands = <String>[];
      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        isWindowsOverride: false,
        localRunner: (command) async {
          commands.add(command.commandLine);
          if (command.commandLine == 'which npm') {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/usr/bin/npm\n',
            );
          }
          if (_isClaudeNpmInstall(command.commandLine) &&
              command.commandLine.contains('/usr/bin/npm')) {
            return const CliInstallerCommandResult(exitCode: 0);
          }
          if (command.commandLine == 'which claude') {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/usr/local/bin/claude\n',
            );
          }
          return const CliInstallerCommandResult(exitCode: 127);
        },
      );

      final result = await installer.install(
        cli: const AgentId('claude'),
        mode: CliInstallMode.local,
      );

      expect(result.success, isTrue);
      expect(result.executablePath, '/usr/local/bin/claude');
      expect(commands.length, 3);
      expect(commands[0], 'which npm');
      expect(_isClaudeNpmInstall(commands[1]), isTrue);
      expect(commands[2], 'which claude');
    },
  );

  test('install returns early when cancelled before installingCli', () async {
    var npmInstallRuns = 0;
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: false,
      localRunner: (command) async {
        if (_isClaudeNpmInstall(command.commandLine)) {
          npmInstallRuns++;
        }
        if (command.commandLine == 'which npm') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/usr/bin/npm\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    var checks = 0;
    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.local,
      isCancelled: () => ++checks > 1,
    );

    expect(result.success, isFalse);
    expect(result.message, 'Cancelled');
    expect(npmInstallRuns, 0);
  });

  test('reports install progress phases locally', () async {
    final phases = <CliInstallPhase>[];
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: false,
      localRunner: (command) async {
        commands.add(command.commandLine);
        if (command.commandLine == 'which npm') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/usr/bin/npm\n',
          );
        }
        if (_isClaudeNpmInstall(command.commandLine) &&
            command.commandLine.contains('/usr/bin/npm')) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine == 'which claude') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/usr/local/bin/claude\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.local,
      onProgress: (progress) => phases.add(progress.phase),
    );

    expect(result.success, isTrue, reason: result.message);
    expect(commands.length, 3);
    expect(commands[0], 'which npm');
    expect(_isClaudeNpmInstall(commands[1]), isTrue);
    expect(commands[2], 'which claude');
    expect(phases, [
      CliInstallPhase.checkingNpm,
      CliInstallPhase.installingCli,
      CliInstallPhase.locatingExecutable,
    ]);
  });

  test('installs Claude Code locally on Windows using where', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: true,
      localRunner: (command) async {
        commands.add(command.commandLine);
        if (command.commandLine == 'where npm') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: r'C:\Program Files\nodejs\npm.cmd',
          );
        }
        if (command.commandLine ==
            r"cmd /c 'C:\Program Files\nodejs\npm.cmd' install -g @anthropic-ai/claude-code") {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine == 'where claude') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: r'C:\Users\alice\AppData\Roaming\npm\claude.cmd',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.local,
    );

    expect(result.success, isTrue);
    expect(
      result.executablePath,
      r'C:\Users\alice\AppData\Roaming\npm\claude.cmd',
    );
    expect(commands, [
      'where npm',
      r"cmd /c 'C:\Program Files\nodejs\npm.cmd' install -g @anthropic-ai/claude-code",
      'where claude',
    ]);
  });

  test(
    'resolves a CLI through its own locator before consulting PATH',
    () async {
      const located = '/home/alice/.opencode/bin/opencode';
      final commands = <String>[];
      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        isWindowsOverride: false,
        localRunner: (command) async {
          final line = command.commandLine.replaceAll('\\', '/');
          commands.add(line);
          if (line.contains('.opencode/bin/opencode')) {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '$located\n',
            );
          }
          return const CliInstallerCommandResult(exitCode: 0);
        },
      );

      final result = await installer.install(
        cli: const AgentId('opencode'),
        mode: CliInstallMode.local,
      );

      expect(result.success, isTrue, reason: result.message);
      expect(result.executablePath, located);
      expect(commands, isNot(contains('which opencode')));
    },
  );

  test('falls back to WSL on Windows when where claude misses', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: true,
      localRunner: (command) async {
        commands.add(command.commandLine);
        if (command.commandLine == 'where npm') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: r'C:\Program Files\nodejs\npm.cmd',
          );
        }
        if (command.commandLine ==
            r"cmd /c 'C:\Program Files\nodejs\npm.cmd' install -g @anthropic-ai/claude-code") {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine == 'where claude') {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (command.commandLine == "wsl.exe bash -ilc 'command -v claude'") {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/home/alice/.npm-global/bin/claude\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.local,
    );

    expect(result.success, isTrue);
    expect(result.executablePath, 'wsl.exe /home/alice/.npm-global/bin/claude');
    expect(commands, [
      'where npm',
      r"cmd /c 'C:\Program Files\nodejs\npm.cmd' install -g @anthropic-ai/claude-code",
      'where claude',
      "wsl.exe bash -ilc 'command -v claude'",
    ]);
  });

  test('bootstraps local Node when npm is missing on Unix', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: false,
      localRunner: (command) async {
        commands.add(command.commandLine);
        if (command.commandLine == 'which npm') {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (command.commandLine == "bash -ilc 'command -v npm'") {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (command.commandLine == "zsh -ilc 'command -v npm'") {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (command.commandLine.contains('nodejs.org/dist/')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '10.9.0\n',
          );
        }
        if (command.commandLine.contains('export PATH=') &&
            _isClaudeNpmInstall(command.commandLine)) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine == 'which claude') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/home/alice/.local/bin/claude\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.local,
    );

    expect(result.success, isTrue);
    expect(result.executablePath, '/home/alice/.local/bin/claude');
    expect(commands[0], 'which npm');
    expect(commands.any((line) => line.contains('nodejs.org/dist/')), isTrue);
    expect(commands.any(_isClaudeNpmInstall), isTrue);
  });

  test('uses login-shell npm on Unix when bare which misses', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: false,
      localRunner: (command) async {
        commands.add(command.commandLine);
        if (command.commandLine == 'which npm') {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (command.commandLine == "bash -ilc 'command -v npm'") {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/opt/homebrew/bin/npm\n',
          );
        }
        if (_isClaudeNpmInstall(command.commandLine) &&
            command.commandLine.contains('/opt/homebrew/bin/npm')) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine == 'which claude') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/opt/homebrew/bin/claude\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.local,
    );

    expect(result.success, isTrue, reason: result.message);
    expect(result.executablePath, '/opt/homebrew/bin/claude');
    expect(commands.length, 4);
    expect(commands[0], 'which npm');
    expect(commands[1], "bash -ilc 'command -v npm'");
    expect(_isClaudeNpmInstall(commands[2]), isTrue);
    expect(commands[3], 'which claude');
    expect(commands.any((line) => line.contains('nodejs.org')), isFalse);
  });

  test('reports local npm install failure', () async {
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: false,
      localRunner: (command) async {
        if (command.commandLine == 'which npm') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/usr/bin/npm\n',
          );
        }
        return const CliInstallerCommandResult(
          exitCode: 1,
          stderr: 'permission denied',
        );
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.local,
    );

    expect(result.success, isFalse);
    expect(result.message, contains('permission denied'));
  });

  test('installs Claude Code on SSH host when remote npm exists', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      sshRunner: (profile, command) async {
        commands.add(command.commandLine);
        if (_isTermuxProbe(command.commandLine)) {
          return _termuxProbeNotTermux();
        }
        if (command.commandLine == 'command -v npm') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/usr/bin/npm\n',
          );
        }
        if (_isNpmVersionProbe(command.commandLine) &&
            command.commandLine.contains('/usr/bin/npm')) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (_isClaudeNpmInstall(command.commandLine) &&
            command.commandLine.contains('/usr/bin/npm')) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (_isRemoteClaudeLocate(command.commandLine)) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/home/alice/.npm-global/bin/claude\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.ssh,
      sshProfile: _profile,
    );

    expect(result.success, isTrue);
    expect(result.executablePath, '/home/alice/.npm-global/bin/claude');
    expect(commands.length, 5);
    expect(_isTermuxProbe(commands[0]), isTrue);
    expect(commands[1], 'command -v npm');
    expect(_isNpmVersionProbe(commands[2]), isTrue);
    expect(_isClaudeNpmInstall(commands[3]), isTrue);
    expect(_isRemoteClaudeLocate(commands[4]), isTrue);
  });

  test('bootstraps Node npm on SSH host when npm is missing', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      sshRunner: (profile, command) async {
        commands.add(command.commandLine);
        if (_isTermuxProbe(command.commandLine)) {
          return _termuxProbeNotTermux();
        }
        if (command.commandLine == 'command -v npm') {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (command.commandLine == "bash -ilc 'command -v npm'") {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (command.commandLine == "zsh -ilc 'command -v npm'") {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (_isPrefixAwareNpmLocate(command.commandLine)) {
          return const CliInstallerCommandResult(exitCode: 1);
        }
        if (command.commandLine.contains('nodejs.org/dist/')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout:
                '/home/alice/.local/share/com.hhoa.teampilot/toolchain/node/v24.15.0/bin/npm\n',
          );
        }
        if (_isClaudeNpmInstall(command.commandLine)) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (_isRemoteClaudeLocate(command.commandLine)) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/home/alice/.local/bin/claude\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.ssh,
      sshProfile: _profile,
    );

    expect(result.success, isTrue, reason: result.message);
    expect(result.executablePath, '/home/alice/.local/bin/claude');
    expect(_isTermuxProbe(commands[0]), isTrue);
    expect(commands[1], 'command -v npm');
    expect(commands.any((line) => line.contains('nodejs.org/dist/')), isTrue);
    expect(commands.any(_isClaudeNpmInstall), isTrue);
  });

  test(
    'uses login-shell npm on SSH host when bare command -v misses',
    () async {
      final commands = <String>[];
      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        sshRunner: (profile, command) async {
          commands.add(command.commandLine);
          if (_isTermuxProbe(command.commandLine)) {
            return _termuxProbeNotTermux();
          }
          if (command.commandLine == 'command -v npm') {
            return const CliInstallerCommandResult(exitCode: 1);
          }
          if (command.commandLine == "bash -ilc 'command -v npm'") {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/opt/homebrew/bin/npm\n',
            );
          }
          if (_isNpmVersionProbe(command.commandLine) &&
              command.commandLine.contains('/opt/homebrew/bin/npm')) {
            return const CliInstallerCommandResult(exitCode: 0);
          }
          if (_isClaudeNpmInstall(command.commandLine) &&
              command.commandLine.contains('/opt/homebrew/bin/npm')) {
            return const CliInstallerCommandResult(exitCode: 0);
          }
          if (_isRemoteClaudeLocate(command.commandLine)) {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/opt/homebrew/bin/claude\n',
            );
          }
          return const CliInstallerCommandResult(exitCode: 127);
        },
      );

      final result = await installer.install(
        cli: const AgentId('claude'),
        mode: CliInstallMode.ssh,
        sshProfile: _profile,
      );

      expect(result.success, isTrue, reason: result.message);
      expect(result.executablePath, '/opt/homebrew/bin/claude');
      expect(commands.length, 6);
      expect(_isTermuxProbe(commands[0]), isTrue);
      expect(commands[1], 'command -v npm');
      expect(commands[2], "bash -ilc 'command -v npm'");
      expect(_isNpmVersionProbe(commands[3]), isTrue);
      expect(_isClaudeNpmInstall(commands[4]), isTrue);
      expect(_isRemoteClaudeLocate(commands[5]), isTrue);
    },
  );

  test('requires an SSH profile for SSH install', () async {
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      sshRunner: (_, _) async => const CliInstallerCommandResult(exitCode: 0),
    );

    final result = await installer.install(
      cli: const AgentId('claude'),
      mode: CliInstallMode.ssh,
    );

    expect(result.success, isFalse);
    expect(result.message, contains('SSH'));
  });

  test(
    'installs Cursor CLI locally on Unix via official curl script',
    () async {
      final commands = <String>[];
      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        isWindowsOverride: false,
        localRunner: (command) async {
          commands.add(command.commandLine);
          if (command.commandLine.contains(
            'curl https://cursor.com/install -fsS | bash',
          )) {
            return const CliInstallerCommandResult(exitCode: 0);
          }
          if (command.commandLine == 'which cursor-agent') {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/home/alice/.local/bin/cursor-agent\n',
            );
          }
          return const CliInstallerCommandResult(exitCode: 127);
        },
      );

      final result = await installer.install(
        cli: const AgentId('cursor'),
        mode: CliInstallMode.local,
      );

      expect(result.success, isTrue, reason: result.message);
      expect(result.executablePath, '/home/alice/.local/bin/cursor-agent');
      expect(commands.length, greaterThanOrEqualTo(2));
      expect(
        commands.any((c) => c.contains('curl https://cursor.com/install')),
        isTrue,
      );
      expect(commands.any((c) => c == 'which cursor-agent'), isTrue);
    },
  );

  test('installs Cursor CLI locally on Windows via PowerShell', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      isWindowsOverride: true,
      localRunner: (command) async {
        commands.add(command.commandLine);
        // The resolver may hand back an absolute shell path, not a bare name.
        final shell = command.executable.toLowerCase();
        if ((shell == 'powershell' || shell.endsWith('powershell.exe')) &&
            command.arguments.any(
              (arg) => arg.contains('cursor.com/install?win32=true'),
            )) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine == 'where cursor-agent') {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: r'C:\Users\alice\.local\bin\cursor-agent.cmd',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('cursor'),
      mode: CliInstallMode.local,
    );

    expect(result.success, isTrue, reason: result.message);
    expect(
      result.executablePath,
      r'C:\Users\alice\.local\bin\cursor-agent.cmd',
    );
    expect(commands.length, 2);
    expect(commands[0], contains('cursor.com/install?win32=true'));
    expect(commands[1], 'where cursor-agent');
  });

  test('installs Cursor CLI on SSH host via official curl script', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      sshRunner: (profile, command) async {
        commands.add(command.commandLine);
        if (_isTermuxProbe(command.commandLine)) {
          return _termuxProbeNotTermux();
        }
        if (_isGlibcProbe(command.commandLine)) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: 'GLIBC=2.31\n',
          );
        }
        if (command.commandLine.contains(
          'curl https://cursor.com/install -fsS | bash',
        )) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine.startsWith('sh -c') &&
            command.commandLine.contains('command -v cursor-agent')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/home/alice/.local/bin/cursor-agent\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('cursor'),
      mode: CliInstallMode.ssh,
      sshProfile: _profile,
    );

    expect(result.success, isTrue, reason: result.message);
    expect(result.executablePath, '/home/alice/.local/bin/cursor-agent');
    expect(commands.length, 4);
    expect(_isTermuxProbe(commands[0]), isTrue);
    expect(_isGlibcProbe(commands[1]), isTrue);
    expect(commands[2], contains('curl https://cursor.com/install'));
    expect(commands[3], startsWith('sh -c'));
  });

  test(
    'streams SSH install output through the streaming runner when asked',
    () async {
      var sshRunnerCalls = 0;
      final streamedCommands = <String>[];
      final streamed = <String>[];
      void Function(String line)? receivedOnOutput;

      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        sshRunner: (profile, command) async {
          sshRunnerCalls++;
          return const CliInstallerCommandResult(
            exitCode: 1,
            stderr: 'unexpected non-streaming call',
          );
        },
        sshStreamingRunner: (profile, command, {onOutput}) async {
          streamedCommands.add(command.commandLine);
          receivedOnOutput = onOutput;
          if (_isTermuxProbe(command.commandLine)) {
            return _termuxProbeNotTermux();
          }
          if (_isGlibcProbe(command.commandLine)) {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: 'GLIBC=2.31\n',
            );
          }
          if (command.commandLine.contains(
            'curl https://cursor.com/install -fsS | bash',
          )) {
            onOutput?.call('downloading cursor-agent');
            return const CliInstallerCommandResult(exitCode: 0);
          }
          if (command.commandLine.startsWith('sh -c') &&
              command.commandLine.contains('command -v cursor-agent')) {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/home/alice/.local/bin/cursor-agent\n',
            );
          }
          return const CliInstallerCommandResult(exitCode: 127);
        },
      );

      final result = await installer.install(
        cli: const AgentId('cursor'),
        mode: CliInstallMode.ssh,
        sshProfile: _profile,
        onOutputLine: streamed.add,
      );

      expect(result.success, isTrue, reason: result.message);
      expect(result.executablePath, '/home/alice/.local/bin/cursor-agent');
      expect(sshRunnerCalls, 0);
      expect(streamedCommands.length, 4);
      expect(
        streamedCommands.any(
          (c) => c.contains('curl https://cursor.com/install'),
        ),
        isTrue,
      );
      expect(receivedOnOutput, isNotNull);
      expect(streamed, contains('downloading cursor-agent'));
    },
  );

  test(
    'falls back to the one-shot SSH runner without an output sink',
    () async {
      var sshRunnerCalls = 0;
      var streamingCalls = 0;

      CliInstallerCommandResult respond(CliInstallerCommand command) {
        if (_isTermuxProbe(command.commandLine)) return _termuxProbeNotTermux();
        if (_isGlibcProbe(command.commandLine)) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: 'GLIBC=2.31\n',
          );
        }
        if (command.commandLine.contains(
          'curl https://cursor.com/install -fsS | bash',
        )) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine.startsWith('sh -c') &&
            command.commandLine.contains('command -v cursor-agent')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/home/alice/.local/bin/cursor-agent\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      }

      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        sshRunner: (profile, command) async {
          sshRunnerCalls++;
          return respond(command);
        },
        sshStreamingRunner: (profile, command, {onOutput}) async {
          streamingCalls++;
          return respond(command);
        },
      );

      final result = await installer.install(
        cli: const AgentId('cursor'),
        mode: CliInstallMode.ssh,
        sshProfile: _profile,
      );

      expect(result.success, isTrue, reason: result.message);
      expect(result.executablePath, '/home/alice/.local/bin/cursor-agent');
      expect(sshRunnerCalls, 4);
      expect(streamingCalls, 0);
    },
  );

  test(
    'installs OpenCode locally on Unix via official v2 curl script',
    () async {
      final commands = <String>[];
      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        isWindowsOverride: false,
        localRunner: (command) async {
          // The locator probes the official dir with a native path separator.
          final line = command.commandLine.replaceAll('\\', '/');
          commands.add(line);
          if (line.contains(
            'curl -fsSL https://opencode.ai/v2/install | bash',
          )) {
            return const CliInstallerCommandResult(exitCode: 0);
          }
          if (line.contains('.opencode/bin/opencode')) {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/home/alice/.opencode/bin/opencode\n',
            );
          }
          return const CliInstallerCommandResult(exitCode: 127);
        },
      );

      final result = await installer.install(
        cli: const AgentId('opencode'),
        mode: CliInstallMode.local,
      );

      expect(result.success, isTrue, reason: result.message);
      expect(result.executablePath, '/home/alice/.opencode/bin/opencode');
      expect(
        commands.any(
          (c) => c.contains('curl -fsSL https://opencode.ai/v2/install'),
        ),
        isTrue,
      );
      expect(commands.any((c) => c.contains('.opencode/bin/opencode')), isTrue);
    },
  );

  test('installs OpenCode on SSH host via official v2 curl script', () async {
    final commands = <String>[];
    final installer = CliInstallerService(
      cliToolRegistry: AgentCatalog.instance,
      sshRunner: (profile, command) async {
        commands.add(command.commandLine);
        if (_isTermuxProbe(command.commandLine)) {
          return _termuxProbeNotTermux();
        }
        if (command.commandLine.contains(
          'curl -fsSL https://opencode.ai/v2/install | bash',
        )) {
          return const CliInstallerCommandResult(exitCode: 0);
        }
        if (command.commandLine.contains('.opencode/bin/opencode')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/home/alice/.opencode/bin/opencode\n',
          );
        }
        if (command.commandLine.startsWith('sh -c') &&
            command.commandLine.contains('command -v opencode')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: '/home/alice/.local/bin/opencode\n',
          );
        }
        return const CliInstallerCommandResult(exitCode: 127);
      },
    );

    final result = await installer.install(
      cli: const AgentId('opencode'),
      mode: CliInstallMode.ssh,
      sshProfile: _profile,
    );

    expect(result.success, isTrue, reason: result.message);
    expect(result.executablePath, '/home/alice/.opencode/bin/opencode');
    expect(_isTermuxProbe(commands[0]), isTrue);
    expect(
      commands.any(
        (c) => c.contains('curl -fsSL https://opencode.ai/v2/install'),
      ),
      isTrue,
    );
  });

  test(
    'installs Codex locally and resolves ~/.local/bin when PATH misses',
    () async {
      if (Platform.isWindows) return;
      final home = Platform.environment['HOME']?.trim() ?? '';
      if (home.isEmpty) return;

      final codexPath = p.join(home, '.local', 'bin', 'codex');
      final codexFile = File(codexPath);
      final hadExisting = codexFile.existsSync();
      final backup = hadExisting ? await codexFile.readAsBytes() : null;
      await Directory(p.dirname(codexPath)).create(recursive: true);
      await codexFile.writeAsString('#!/bin/sh\n');
      addTearDown(() async {
        if (backup != null) {
          await codexFile.writeAsBytes(backup);
        } else if (await codexFile.exists()) {
          await codexFile.delete();
        }
      });

      final commands = <String>[];
      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        isWindowsOverride: false,
        localRunner: (command) async {
          commands.add(command.commandLine);
          if (command.commandLine == 'which npm') {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/usr/bin/npm\n',
            );
          }
          if (_isCodexNpmInstall(command.commandLine)) {
            return const CliInstallerCommandResult(exitCode: 0);
          }
          if (command.commandLine == 'which codex') {
            return const CliInstallerCommandResult(exitCode: 1);
          }
          if (command.executable == 'bash' || command.executable == 'zsh') {
            return const CliInstallerCommandResult(exitCode: 1);
          }
          return const CliInstallerCommandResult(exitCode: 127);
        },
      );

      final result = await installer.install(
        cli: const AgentId('codex'),
        mode: CliInstallMode.local,
      );

      expect(result.success, isTrue, reason: result.message);
      expect(result.executablePath, codexPath);
      expect(_isCodexNpmInstall(commands[1]), isTrue);
    },
  );

  test(
    'fails when Codex npm install succeeds but executable cannot be located',
    () async {
      if (Platform.isWindows) return;
      if (CliToolLocator.wellKnownLocalBinPath('codex') != null) return;

      final installer = CliInstallerService(
        cliToolRegistry: AgentCatalog.instance,
        isWindowsOverride: false,
        localRunner: (command) async {
          if (command.commandLine == 'which npm') {
            return const CliInstallerCommandResult(
              exitCode: 0,
              stdout: '/usr/bin/npm\n',
            );
          }
          if (_isCodexNpmInstall(command.commandLine)) {
            return const CliInstallerCommandResult(exitCode: 0);
          }
          if (command.commandLine == 'which codex') {
            return const CliInstallerCommandResult(exitCode: 1);
          }
          if (command.executable == 'bash' || command.executable == 'zsh') {
            return const CliInstallerCommandResult(exitCode: 1);
          }
          return const CliInstallerCommandResult(exitCode: 127);
        },
      );

      final result = await installer.install(
        cli: const AgentId('codex'),
        mode: CliInstallMode.local,
      );

      expect(result.success, isFalse);
      expect(result.message, contains('could not be located'));
    },
  );
}

const _profile = SshProfile(
  id: 'ssh-1',
  name: 'dev',
  host: 'example.com',
  username: 'alice',
);
