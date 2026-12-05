import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('UI contributions stay outside the runtime dependency closure', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final production = pubspec.split('dev_dependencies:').first;
    final forbiddenImport = RegExp(
      r"""(?:import|export)\s+['"](?:package:teampilot/|package:shared_ui/|"""
      r'''package:teampilot_agents_bundle/|package:teampilot_agent_api/|'''
      r'''package:teampilot_agent_runtime/|package:teampilot_agent_(?!contracts/)[^/]+/)''',
    );

    expect(production, contains('sdk: flutter'));
    expect(production, contains('teampilot_agent_contracts:'));
    expect(production, isNot(contains('teampilot_agent_runtime')));
    expect(production, isNot(contains('teampilot_agent_api')));
    expect(production, isNot(contains('teampilot_agents_bundle')));
    expect(production, isNot(contains('shared_ui')));
    expect(production, isNot(contains('teampilot-agents/')));

    final files = Directory('lib')
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      expect(
        forbiddenImport.hasMatch(file.readAsStringSync()),
        isFalse,
        reason: '${file.path} crosses the UI contribution boundary',
      );
    }
  });

  test('UI source files stay within the size limit', () {
    for (final file
        in Directory('lib')
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      expect(
        file.readAsLinesSync().length,
        lessThanOrEqualTo(600),
        reason: file.path,
      );
    }
  });
}
