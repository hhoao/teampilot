import 'dart:io';

import 'package:test/test.dart';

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
