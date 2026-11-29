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

    expect(host.runLocalScripts, hasLength(2));
    expect(host.runLocalScripts.first.powershell, contains('opencode-windows'));
    expect(
      host.runLocalScripts.first.posix,
      contains('opencode.ai/v2/install'),
    );
    expect(
      host.runLocalScripts.last.powershell,
      contains(r'.opencode\bin\opencode.exe'),
    );
  });
}
