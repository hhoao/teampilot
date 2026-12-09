import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Mirrors the production `--version` probe format. Kept literal on purpose so
/// a format change in the implementation fails these tests.
String _versionCmd(String path) =>
    "sh -c 'test -x \"$path\" && \"$path\" --version'";

void main() {
  const capability = OpencodeExecutableCapability();

  SshCommandRunner runner(Map<String, SshCommandResult> byCommand) {
    return (command) async =>
        byCommand[command] ?? const SshCommandResult(exitCode: 1, stdout: '');
  }

  SshCommandResult ok(String stdout) =>
      SshCommandResult(exitCode: 0, stdout: '$stdout\n');

  test(
    'locateRemote returns the official v2 bin when it reports a v2 banner',
    () async {
      const path = '/home/alice/.opencode/bin/opencode';
      final located = await capability.locateRemote(
        runner({
          opencodeOfficialRemoteBinProbe: ok(path),
          _versionCmd(path): ok('2.0.24'),
          'command -v opencode': ok('/home/alice/.local/bin/opencode'),
        }),
      );
      expect(located, path);
    },
  );

  test(
    'locateRemote rejects a v1-only remote so the panel offers v2 install',
    () async {
      const path = '/home/alice/.local/bin/opencode';
      final located = await capability.locateRemote(
        runner({
          'command -v opencode': ok(path),
          _versionCmd(path): ok('1.18.4'),
        }),
      );
      expect(located, isNull);
    },
  );

  test(
    'locateRemote keeps the path when the version banner is unreadable',
    () async {
      const path = '/opt/opencode';
      final located = await capability.locateRemote(
        runner({'command -v opencode': ok(path)}),
      );
      expect(located, path);
    },
  );

  test('OpenCode latest version source is the update API', () {
    final source = capability.latestVersionSource;
    expect(source, isA<HttpLatestVersionSource>());
    final http = source as HttpLatestVersionSource;
    expect(
      http.uri.toString(),
      'https://opencode.ai/update/api/latest/cli/opencode',
    );
    expect(http.jsonField, 'version');
  });
}
