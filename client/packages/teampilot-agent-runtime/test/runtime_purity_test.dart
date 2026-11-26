import 'dart:io';

import 'package:test/test.dart';

void main() {
  final lib = Directory('lib');

  test('runtime library is pure Dart', () {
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
          r"""(?:import|export)\s+['"](?:package:flutter/|dart:io|package:dartssh2/|package:flutter_pty|package:teampilot/|package:teampilot_agents_bundle/|package:teampilot_agent_api/|package:teampilot_agent_ui/|package:teampilot_agent_(?!kernel/|contracts/)[^/]+/)""",
        ).hasMatch(source),
        isFalse,
        reason: '${file.path} crosses the pure-Dart runtime boundary',
      );
    }
  });

  test('runtime source files stay within the size limit', () {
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

  test('runtime source excludes app and legacy agent APIs', () {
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

  test('IO helper lives outside the pure library', () {
    expect(File('bin/apply_plan_helper.dart').existsSync(), true);
  });

  test('runtime pubspec has no Flutter or host transport dependencies', () {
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
