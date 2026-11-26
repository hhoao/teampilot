import 'dart:io';

import 'package:test/test.dart';

import '../../teampilot-agent-contracts/test/pure_dart_dependency_closure.dart';

void main() {
  final lib = Directory('lib');

  test('TUI library has no host, Flutter, app, registry, or runtime imports', () {
    final files = lib
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();

    expect(files, isNotEmpty);
    final forbidden = RegExp(
      r"""(?:import|export)\s+['"](?:dart:io|package:flutter(?:/|_)|package:dartssh2|package:flutter_pty|package:flutter_alacritty|package:teampilot/|package:teampilot_agents_bundle/|package:teampilot_agent_(?!contracts/)[^/]+/|(?:\.\./){2,})""",
    );
    for (final file in files) {
      expect(
        forbidden.hasMatch(file.readAsStringSync()),
        isFalse,
        reason: '${file.path} crosses the pure-Dart TUI boundary',
      );
    }
  });

  test('TUI production dependency closure stays pure Dart', () {
    expectPureDartDependencyClosure(packageName: 'teampilot_agent_tui');
  });

  test('TUI raw payload maps stay at the observation decoder boundary', () {
    final rawMap = RegExp(r'Map\s*<\s*String\s*,\s*Object\?\s*>');
    const boundaries = {'tui_protocol_event.dart', 'tui_event_decoder.dart'};
    for (final file
        in lib
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      if (boundaries.contains(file.uri.pathSegments.last)) continue;
      expect(
        rawMap.hasMatch(file.readAsStringSync()),
        isFalse,
        reason: '${file.path} exposes a raw JSON map',
      );
    }
  });

  test('Plan 8 TUI tests stay within the size limit', () {
    const names = {
      'tui_event_decoder_test.dart',
      'tui_seat_channel_events_test.dart',
      'tui_seat_channel_behavior_test.dart',
      'tui_seat_composition_test.dart',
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

    expect(production, contains('equatable: ^2.0.5'));
    expect(production, contains('meta: ^1.16.0'));
    expect(production, contains('teampilot_agent_contracts:'));
    expect(production, isNot(contains('sdk: flutter')));
    expect(production, isNot(contains('dart:io')));
    expect(production, isNot(contains('dartssh2')));
    expect(production, isNot(contains('flutter')));
    expect(production, isNot(contains('teampilot_agent_api')));
    expect(production, isNot(contains('teampilot_agent_runtime')));
    expect(production, isNot(contains('teampilot_agents_bundle')));
    expect(pubspec, contains('fake_async: ^1.3.1'));
    expect(pubspec, contains('teampilot_agent_runtime:'));
  });

  test(
    'protocol config contains no identity target transport or event stream',
    () {
      final source = File(
        'lib/src/tui_protocol_config.dart',
      ).readAsStringSync();

      for (final forbidden in [
        'AgentId',
        'WorkTarget',
        'ExecutionTransport',
        'ByteChannel',
        'TuiProtocolEvent',
        'SSH',
      ]) {
        expect(source, isNot(contains(forbidden)));
      }
    },
  );

  test('every TUI library file stays at or below 600 lines', () {
    final files = lib
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();

    expect(files, isNotEmpty);
    for (final file in files) {
      expect(
        file.readAsStringSync().split('\n').length,
        lessThanOrEqualTo(600),
        reason: '${file.path} must be split by responsibility',
      );
    }
  });
}
