import 'dart:io';

import 'package:test/test.dart';

void main() {
  final lib = Directory('lib');

  test('ACP driver library depends only on contracts and acpd', () {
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
          r"""(?:import|export)\s+['"](?:package:flutter/|dart:io|package:dartssh2/|package:flutter_pty|package:teampilot/|package:teampilot_agents_bundle/|package:teampilot_agent_api/|package:teampilot_agent_ui/|package:teampilot_agent_runtime/)""",
        ).hasMatch(source),
        isFalse,
        reason: '${file.path} crosses the pure-Dart ACP driver boundary',
      );
    }
  });

  test('pubspec keeps runtime and host adapters out of dependencies', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final production = pubspec.split('dev_dependencies:').first;

    expect(production, isNot(contains('sdk: flutter')));
    expect(production, isNot(contains('dartssh2')));
    expect(production, isNot(contains('flutter_pty')));
    expect(production, isNot(contains('teampilot_agents_bundle')));
    expect(production, isNot(contains('teampilot_agent_runtime')));
    expect(production, isNot(contains('teampilot_agent_api')));
    expect(production, isNot(contains('teampilot_agent_ui')));
    expect(pubspec, contains('acpd_test:'));
  });
}
