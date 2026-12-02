import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final root = Directory.current.path.endsWith('teampilot-agent-copilot')
      ? Directory.current
      : Directory('packages/teampilot-agents/teampilot-agent-copilot');

  test('pubspec names the package and ships the icon and i18n assets', () {
    final pubspec = File('${root.path}/pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('name: teampilot_agent_copilot'));
    expect(pubspec, contains('sdk: ^3.8.1'));
    expect(pubspec, contains('assets/copilot.svg'));
    expect(pubspec, contains('assets/i18n/'));
    expect(
      File('${root.path}/assets/copilot.svg').readAsStringSync(),
      contains('svg'),
    );
  });

  test('both locales publish displayName GitHub Copilot', () {
    for (final locale in ['en', 'zh']) {
      final file = File('${root.path}/assets/i18n/copilot_$locale.i18n.json');
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(json['displayName'], 'GitHub Copilot');
    }
  });
}
