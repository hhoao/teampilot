import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/cli_version_display.dart';

void main() {
  test('isVersionUpdateAvailable compares normalized tokens, not semver', () {
    expect(
      isVersionUpdateAvailable(installed: '0.42.0', latest: '0.44.1'),
      isTrue,
    );
    expect(
      isVersionUpdateAvailable(installed: '0.44.1', latest: '0.44.1'),
      isFalse,
    );
    expect(isVersionUpdateAvailable(installed: null, latest: '0.44.1'), isFalse);
    expect(
      isVersionUpdateAvailable(
        installed: '2.1.4 (Claude Code)',
        latest: '2.1.4',
      ),
      isFalse,
    );
    expect(
      isVersionUpdateAvailable(
        installed: '2.1.4 (Claude Code)',
        latest: '2.2.0',
      ),
      isTrue,
    );
    expect(
      isVersionUpdateAvailable(installed: 'v0.44.1', latest: '0.44.1'),
      isFalse,
    );
    expect(
      isVersionUpdateAvailable(
        installed: 'agentclientprotocol/codex-acp 2.2.2',
        latest: '2.2.2',
      ),
      isFalse,
    );
  });

  test('displayCliVersion prefers the version token', () {
    expect(displayCliVersion('2.1.4 (Claude Code)', '—'), '2.1.4');
    expect(displayCliVersion('v0.44.1', '—'), '0.44.1');
    expect(displayCliVersion(null, '—'), '—');
    expect(displayCliVersion('  ', '—'), '—');
  });
}
