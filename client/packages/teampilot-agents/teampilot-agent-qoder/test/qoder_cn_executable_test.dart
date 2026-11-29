import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('CN executable identity and installer availability', () {
    const cap = QoderCnExecutableCapability();

    expect(cap.defaultExecutableName, 'qoderclicn');
    expect(cap.preferencesPathKey, 'qoder-cn');
    expect(cap.supportsInstaller, isTrue);
    expect(
      QoderCnExecutableCapability.installScript,
      'curl -fsSL https://qoder.com.cn/install | bash',
    );
    expect(
      QoderCnExecutableCapability.installPlatformScript.powershell,
      contains('qoder.com.cn/install.ps1'),
    );
    expect(
      QoderCnExecutableCapability.installPlatformScript.cmd,
      contains('qoder.com.cn/install.cmd'),
    );
  });

  test('remote locate probes qoderclicn', () async {
    var command = '';
    final path = await const QoderCnExecutableCapability().locateRemote((
      value,
    ) async {
      command = value;
      return const SshCommandResult(
        exitCode: 0,
        stdout: '/usr/local/bin/qoderclicn\n',
      );
    });

    expect(command, contains('qoderclicn'));
    expect(path, '/usr/local/bin/qoderclicn');
  });
}
