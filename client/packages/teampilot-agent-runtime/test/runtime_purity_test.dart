import 'dart:io';

import 'package:test/test.dart';

import '../../teampilot-agent-contracts/test/pure_dart_dependency_closure.dart';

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

  test(
    'event history and projection code does not expose raw payload maps',
    () {
      final rawMap = RegExp(r'Map\s*<\s*String\s*,\s*Object\?\s*>');
      for (final directory in [
        Directory('lib/src/events'),
        Directory('lib/src/history'),
        Directory('lib/src/projection'),
      ]) {
        for (final file
            in directory
                .listSync(recursive: true, followLinks: false)
                .whereType<File>()
                .where((file) => file.path.endsWith('.dart'))) {
          expect(
            rawMap.hasMatch(file.readAsStringSync()),
            isFalse,
            reason: '${file.path} exposes a raw JSON map',
          );
        }
      }
    },
  );

  test('projection stays independent of seat and history execution', () {
    final forbidden = RegExp(
      r"""(?:import|export)\s+['"](?:[^'"]*(?:seat_runtime|agent_runtime|history/|events/)|package:teampilot_agent_runtime/)""",
    );
    for (final file
        in Directory('lib/src/projection')
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      expect(
        forbidden.hasMatch(file.readAsStringSync()),
        isFalse,
        reason: '${file.path} crosses the pure projection boundary',
      );
    }
  });

  test('event history and projection resources are instance owned', () {
    final mutableStaticResource = RegExp(
      r'\bstatic\s+(?:late\s+)?(?:final\s+)?'
      r'(?:Map|Set|List|Completer|StreamController|Timer|'
      r'HistoryWorkerPool|RuntimeHistoryReader)\b',
    );
    for (final directory in [
      Directory('lib/src/events'),
      Directory('lib/src/history'),
      Directory('lib/src/projection'),
    ]) {
      for (final file
          in directory
              .listSync(recursive: true, followLinks: false)
              .whereType<File>()
              .where((file) => file.path.endsWith('.dart'))) {
        expect(
          mutableStaticResource.hasMatch(file.readAsStringSync()),
          isFalse,
          reason: '${file.path} declares process-global runtime state',
        );
      }
    }
    final runtime = File('lib/src/agent_runtime.dart').readAsStringSync();
    final reader = File(
      'lib/src/history/runtime_history_reader.dart',
    ).readAsStringSync();
    expect(runtime, contains('final HistoryReader? _historyReader;'));
    expect(runtime, contains('await _historyReader?.close();'));
    expect(reader, contains('final HistoryWorkerPool _workerPool;'));
    expect(reader, contains('await _workerPool.close();'));
  });

  test('Plan 8 runtime tests stay within the size limit', () {
    const names = {
      'broadcast_event_publisher_test.dart',
      'history_worker_pool_test.dart',
      'interaction_dispatcher_test.dart',
      'jsonl_event_journal_test.dart',
      'memory_event_storage_test.dart',
      'projection_runner_test.dart',
      'runtime_event_ingress_test.dart',
      'runtime_history_reader_test.dart',
      'runtime_projection_test.dart',
      'seat_event_journal_test.dart',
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

  test('IO helper lives outside the pure library', () {
    expect(File('bin/apply_plan_helper.dart').existsSync(), true);
  });

  test('runtime production dependency closure stays pure Dart', () {
    expectPureDartDependencyClosure(packageName: 'teampilot_agent_runtime');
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
