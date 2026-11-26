import 'dart:io';

import 'package:test/test.dart';

void main() {
  final lib = Directory('lib');

  test('contracts library is pure Dart', () {
    final files = lib
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();

    expect(files, isNotEmpty);
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        RegExp(
          r"""(?:import|export)\s+['"](?:package:flutter/|dart:io|package:dartssh2/|package:flutter_pty|package:teampilot/|package:teampilot_agents_bundle/|package:teampilot_agent_api/|package:teampilot_agent_ui/|package:teampilot_agent_(?!kernel/)[^/]+/)""",
        ).hasMatch(source),
        isFalse,
        reason: '${file.path} crosses the pure-Dart contracts boundary',
      );
    }
  });

  test('contracts source files stay within the size limit', () {
    for (final file in Directory(
      'lib/src',
    ).listSync(recursive: true, followLinks: false).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      expect(
        file.readAsLinesSync().length,
        lessThanOrEqualTo(600),
        reason: file.path,
      );
    }
  });

  test('contracts source excludes app and legacy agent APIs', () {
    final legacyApi = RegExp(
      r'\b(?:CliToolRegistry|ProviderCapability|CliSessionCapability|'
      r'CliLaunchSecurityCapability|AgentUiFactory|TeamProfile|ChatTab|'
      r'Cubit|BuildContext)\b',
    );
    for (final file
        in lib
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      expect(
        legacyApi.hasMatch(file.readAsStringSync()),
        isFalse,
        reason: '${file.path} references an app or legacy agent API',
      );
    }
  });

  test('contracts pubspec has no Flutter or host transport dependencies', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    expect(pubspec, isNot(contains('sdk: flutter')));
    expect(pubspec, isNot(contains('dartssh2')));
    expect(pubspec, isNot(contains('flutter_pty')));
    expect(pubspec, isNot(contains('teampilot_agents_bundle')));
    expect(pubspec, isNot(contains('teampilot_agent_api')));
    expect(pubspec, isNot(contains('teampilot_agent_ui')));
    expect(pubspec, isNot(contains('teampilot:')));
  });
}
