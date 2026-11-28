import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';

void main() {
  test('splits a wsl command into executable and prefix args', () {
    final invocation = CliInvocation.fromExecutable(
      'wsl.exe /usr/local/bin/flashskyai',
    );

    expect(invocation.executable, 'wsl.exe');
    expect(invocation.prefixArgs, ['/usr/local/bin/flashskyai']);
    expect(invocation.withArgs(['--team', 'agent']), [
      '/usr/local/bin/flashskyai',
      '--team',
      'agent',
    ]);
    if (invocation.usesWsl) {
      expect(
        invocation.withArgs(
          ['--team', 'agent'],
          environment: const {'LLM_CONFIG_PATH': '/mnt/c/config.json'},
        ),
        [
          'env',
          'LLM_CONFIG_PATH=/mnt/c/config.json',
          '/usr/local/bin/flashskyai',
          '--team',
          'agent',
        ],
      );
    }
  });

  test('converts drive-letter paths for wsl cli calls', () {
    expect(
      LaunchCommandBuilder.windowsPathToWsl(r'C:\Users\hhoa\git\agent'),
      '/mnt/c/Users/hhoa/git/agent',
    );
    expect(LaunchCommandBuilder.windowsPathToWsl(r'D:\'), '/mnt/d');
    expect(
      LaunchCommandBuilder.windowsPathToWsl(
        r'\\wsl.localhost\Ubuntu\home\hhoa\workspace',
      ),
      '/home/hhoa/workspace',
    );
    expect(
      LaunchCommandBuilder.windowsPathToWsl(
        r'\wsl.localhost\Ubuntu\home\hhoa\workspace',
      ),
      '/home/hhoa/workspace',
    );
  });

  test('converts WSL mount paths back to Windows drive paths', () {
    expect(
      LaunchCommandBuilder.wslPathToWindows('/mnt/c/Users/haung/Documents'),
      r'C:\Users\haung\Documents',
    );
    expect(LaunchCommandBuilder.wslPathToWindows('/mnt/d'), r'D:\');
    expect(LaunchCommandBuilder.wslPathToWindows('/tmp/work'), isNull);
  });

  test('treats WSL UNC executable paths as wsl invocations on Windows', () {
    final invocation = CliInvocation.fromExecutable(
      r'\\wsl.localhost\Ubuntu\home\hhoa\flashskyai\dist\flashskyai',
    );

    if (invocation.usesWsl) {
      expect(invocation.executable, 'wsl.exe');
      expect(invocation.prefixArgs, ['/home/hhoa/flashskyai/dist/flashskyai']);
    }
  });

  test(
    'treats single-slash WSL executable paths as wsl invocations on Windows',
    () {
      final invocation = CliInvocation.fromExecutable(
        r'\wsl.localhost\Ubuntu\home\hhoa\flashskai-ubuntu-wsl\dist\flashskyai',
      );

      if (invocation.usesWsl) {
        expect(invocation.executable, 'wsl.exe');
        expect(invocation.prefixArgs, [
          '/home/hhoa/flashskai-ubuntu-wsl/dist/flashskyai',
        ]);
      }
    },
  );

  test('keeps backslashes in quoted Windows executable paths', () {
    final invocation = CliInvocation.fromExecutable(
      r'"C:\Program Files\FlashskyAI\flashskyai.exe"',
    );

    expect(
      invocation.executable,
      r'C:\Program Files\FlashskyAI\flashskyai.exe',
    );
    expect(invocation.prefixArgs, isEmpty);
  });

  test('keeps explicit wsl distribution options unchanged', () {
    final invocation = CliInvocation.fromExecutable(
      'wsl.exe -d Ubuntu flashskyai',
    );

    if (invocation.usesWsl) {
      expect(invocation.prefixArgs, ['-d', 'Ubuntu', 'flashskyai']);
    }
  });

  test('assembled launch arguments convert workspace paths for WSL', () {
    final args = LaunchCommandBuilder.buildArgumentsFromContext(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      CliLaunchContext(
        team: const TeamProfile(
          id: 'team',
          name: 'agent',
          cli: AgentId('flashskyai'),
        ),
        member: const TeamMemberConfig(id: 'member', name: 'member'),
        workingDirectory: r'C:\Users\hhoa\git\agent',
        additionalDirectories: const [r'D:\data'],
        useWslPaths: true,
      ),
    );

    expect(
      args,
      containsAllInOrder([
        '--dir',
        '/mnt/c/Users/hhoa/git/agent',
        '--add-dir',
        '/mnt/d/data',
      ]),
    );
  });
}
