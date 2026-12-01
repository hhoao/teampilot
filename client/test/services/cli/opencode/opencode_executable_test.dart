import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';

import '../fake_cli_installer_host.dart';

void main() {
  test('Windows install uses the standalone zip, not bash', () async {
    final host = FakeCliInstallerHost(
      windows: true,
      sshResponses: (_) => const CliInstallerCommandResult(exitCode: 1),
    );

    await const OpencodeExecutableCapability().install(
      CliInstallContext(
        mode: CliInstallMode.local,
        host: host,
        hostEnvironment: host.hostEnvironment,
      ),
    );

    expect(host.runLocalScripts, hasLength(1));
    expect(
      host.runLocalScripts.single.powershell,
      contains('opencode-windows'),
    );
    expect(
      host.runLocalScripts.single.posix,
      contains('opencode.ai/v2/install'),
    );
  });

  test('local install leaves locating to the shared resolver', () async {
    const installed = r'C:\Users\alice\.opencode\bin\opencode.exe';
    final host = FakeCliInstallerHost(
      windows: true,
      executablePaths: const {'opencode': installed},
      sshResponses: (_) => const CliInstallerCommandResult(exitCode: 1),
    );

    final result = await const OpencodeExecutableCapability().install(
      CliInstallContext(
        mode: CliInstallMode.local,
        host: host,
        hostEnvironment: host.hostEnvironment,
      ),
    );

    expect(host.locatedExecutables, ['opencode']);
    expect(result.success, isTrue);
    expect(result.executablePath, installed);
  });

  test(
    'a finished install with no resolvable binary is reported as such',
    () async {
      final host = FakeCliInstallerHost(
        windows: true,
        sshResponses: (_) => const CliInstallerCommandResult(exitCode: 1),
      );

      final result = await const OpencodeExecutableCapability().install(
        CliInstallContext(
          mode: CliInstallMode.local,
          host: host,
          hostEnvironment: host.hostEnvironment,
        ),
      );

      expect(result.success, isFalse);
      expect(result.message, contains('could not be located'));
      expect(result.message, isNot(contains('PATH')));
    },
  );
}
