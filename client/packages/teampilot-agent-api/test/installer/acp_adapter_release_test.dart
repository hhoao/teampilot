import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

const _release = AcpAdapterRelease(
  id: 'antigravity-acp',
  version: '1.5.2',
  binaryTargets: {
    'linux-x86_64': AcpBinaryTarget(
      archive: 'https://example.test/linux-x86_64.zip',
      cmd: './agy_acp_server.par',
      args: ['--uid='],
      sha256: 'aa',
    ),
    'linux-aarch64': AcpBinaryTarget(
      archive: 'https://example.test/linux-arm64.zip',
      cmd: './agy_acp_server.par',
      sha256: 'bb',
    ),
  },
);

void main() {
  test('normalizes x64 and arm64 aliases to registry target keys', () {
    expect(acpBinaryTargetKey(os: 'linux', arch: 'x64'), 'linux-x86_64');
    expect(acpBinaryTargetKey(os: 'linux', arch: 'x86_64'), 'linux-x86_64');
    expect(acpBinaryTargetKey(os: 'linux', arch: 'arm64'), 'linux-aarch64');
    expect(acpBinaryTargetKey(os: 'linux', arch: 'aarch64'), 'linux-aarch64');
    expect(acpBinaryTargetKey(os: 'plan9', arch: 'x64'), isNull);
    expect(acpBinaryTargetKey(os: 'linux', arch: 'sparc'), isNull);
  });

  test('covers every published os/arch pair', () {
    for (final os in ['darwin', 'linux', 'windows']) {
      expect(acpBinaryTargetKey(os: os, arch: 'x64'), '$os-x86_64');
      expect(acpBinaryTargetKey(os: os, arch: 'arm64'), '$os-aarch64');
    }
  });

  test('selects the target for the host', () {
    final target = selectBinaryTarget(_release, os: 'linux', arch: 'arm64');
    expect(target, isNotNull);
    expect(target!.archive, 'https://example.test/linux-arm64.zip');
    expect(target.sha256, 'bb');
  });

  test('returns null for an unpublished platform', () {
    expect(selectBinaryTarget(_release, os: 'windows', arch: 'x64'), isNull);
  });
}
