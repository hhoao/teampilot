import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'result.dart';

/// The JSON artifact is the primary output; console lines are a courtesy.
class BenchReport {
  BenchReport({
    required this.scenarios,
    List<String> extraNotes = const <String>[],
    this.viewSize = const <int>[600, 400],
    this.dpr = 1.0,
  }) : _extraNotes = extraNotes;

  final List<BenchScenarioResult> scenarios;
  final List<String> _extraNotes;
  final List<int> viewSize;
  final double dpr;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema': 'chat_ui_bench/1',
    'generatedAt': DateTime.now().toUtc().toIso8601String(),
    'env': _environment(viewSize, dpr),
    'scenarios': <Object?>[for (final scenario in scenarios) scenario.toJson()],
    'notes': <String>[
      'raster not measured',
      'Ahem font',
      'fake clock',
      ..._extraNotes,
    ],
  };

  Future<File> write({String path = 'build/chat_ui_bench.json'}) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(toJson()),
    );
    return file;
  }

  void printSummary() {
    for (final scenario in scenarios) {
      final json = scenario.toJson();
      final summary = json['summary'] as Map<String, Object?>;
      debugPrint(
        '${scenario.id} '
        'frames=${scenario.frames?.length ?? 0} '
        'samples=${scenario.samples?.length ?? 0} '
        'medianUs=${summary['medianUs']} '
        'growth=${summary['growth']} '
        'compileFrames=${summary['compileFrames'] ?? 0}',
      );
    }
  }
}

Map<String, Object?> _environment(List<int> viewSize, double dpr) =>
    <String, Object?>{
      'gitSha': _gitSha(),
      'dart': Platform.version.split(' ').first,
      'flutter': Platform.environment['FLUTTER_VERSION'] ?? 'unknown',
      'viewSize': viewSize,
      'dpr': dpr,
      'locale': 'en',
      'font': 'Ahem (flutter_test default)',
    };

String _gitSha() {
  try {
    final result = Process.runSync('git', <String>[
      'rev-parse',
      '--short',
      'HEAD',
    ]);
    final sha = result.stdout.toString().trim();
    return sha.isEmpty ? 'unknown' : sha;
  } on Object {
    return 'unknown';
  }
}
