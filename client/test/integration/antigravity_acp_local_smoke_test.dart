@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/acp/acp_registry_release_source.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';

/// Smoke: the registry is reachable and publishes the adapter TeamPilot pins.
///
/// Skipped when the machine is offline; this is not a substitute for the
/// in-session `SKILL.md` read, which needs a logged-in adapter.
void main() {
  test('registry publishes the antigravity adapter', () async {
    final root = await Directory.systemTemp.createTemp('acp-registry-smoke-');
    addTearDown(() => root.delete(recursive: true));
    final storage = HomeStorage.forTesting(
      filesystem: LocalFilesystem(),
      paths: AppPaths(root.path),
    );
    final source = AcpRegistryReleaseSource(storage: storage);

    final release = await source.releaseFor('antigravity-acp');
    if (release == null) {
      markTestSkipped('ACP registry unreachable');
      return;
    }
    expect(release.version, matches(RegExp(r'^\d+\.\d+\.\d+')));
    expect(release.binaryTargets, isNotEmpty);
    for (final target in release.binaryTargets.values) {
      expect(target.archive, startsWith('https://'));
      expect(target.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
    }
  });
}
