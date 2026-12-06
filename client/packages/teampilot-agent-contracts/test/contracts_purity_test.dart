import 'dart:io';

import 'package:test/test.dart';

import 'pure_dart_dependency_closure.dart';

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
    for (final file
        in lib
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

  test('contracts test files stay within the size limit', () {
    for (final file
        in Directory('test')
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

  test(
    'typed event and history contracts confine raw maps to declared boundaries',
    () {
      final rawMap = RegExp(r'Map\s*<\s*String\s*,\s*Object\?\s*>');
      const rawMapBoundaries = {
        'event_codec.dart',
        'event_codec_payload.dart',
        'event_codec_tool.dart',
        'hook_event_codec.dart',
        'agent_event.dart',
      };
      for (final directory in [
        Directory('lib/src/events'),
        Directory('lib/src/history'),
      ]) {
        for (final file
            in directory
                .listSync(recursive: true, followLinks: false)
                .whereType<File>()
                .where((file) => file.path.endsWith('.dart'))
                .where(
                  (file) =>
                      !rawMapBoundaries.contains(file.uri.pathSegments.last),
                )) {
          expect(
            rawMap.hasMatch(file.readAsStringSync()),
            isFalse,
            reason: '${file.path} exposes a raw JSON map',
          );
        }
      }
    },
  );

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

  test('contracts production dependency closure stays pure Dart', () {
    expectPureDartDependencyClosure(packageName: 'teampilot_agent_contracts');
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
