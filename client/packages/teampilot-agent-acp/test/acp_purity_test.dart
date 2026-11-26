import 'dart:io';

import 'package:test/test.dart';

import '../../teampilot-agent-contracts/test/pure_dart_dependency_closure.dart';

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

  test('ACP production dependency closure stays pure Dart', () {
    expectPureDartDependencyClosure(packageName: 'teampilot_agent_acp');
  });

  test('ACP event decoding does not leak raw payload maps', () {
    final rawMap = RegExp(r'Map\s*<\s*String\s*,\s*Object\?\s*>');
    for (final name in ['acp_event_decoder.dart', 'acp_seat_channel.dart']) {
      final source = File('lib/src/$name').readAsStringSync();
      expect(rawMap.hasMatch(source), isFalse, reason: name);
    }
  });

  test('every ACP library file stays at or below 600 lines', () {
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

  test('Plan 8 ACP tests stay within the size limit', () {
    const names = {
      'acp_event_decoder_test.dart',
      'acp_seat_channel_events_test.dart',
      'acp_seat_composition_test.dart',
    };
    for (final file
        in Directory('test')
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => names.contains(file.uri.pathSegments.last))) {
      expect(
        file.readAsLinesSync().length,
        lessThanOrEqualTo(600),
        reason: file.path,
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
