import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'report.dart';
import 'result.dart';

void main() {
  test('write creates parent directories and emits the schema', () async {
    final dir = await Directory.systemTemp.createTemp('chat_bench_report_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final report = BenchReport(
      scenarios: [
        BenchScenarioResult.samples(
          id: 'cold_render',
          params: const {'turns': 2},
          samples: const [BenchSample(run: 0, us: 100, builds: 5)],
        ),
      ],
    );

    final file = await report.write(path: '${dir.path}/nested/out.json');
    final json = jsonDecode(await file.readAsString()) as Map<String, Object?>;

    expect(json['schema'], 'chat_ui_bench/1');
    expect(json['notes'], isA<List<Object?>>());
    final scenarios = json['scenarios'] as List<Object?>;
    expect((scenarios.single as Map<String, Object?>)['id'], 'cold_render');
  });

  test('toJson carries environment metadata', () {
    final json = BenchReport(scenarios: const []).toJson();
    final env = json['env'] as Map<String, Object?>;
    expect(env['gitSha'], isA<String>());
    expect(env['viewSize'], [600, 400]);
    expect(env['dpr'], 1.0);
    expect(env['locale'], 'en');
  });
}
