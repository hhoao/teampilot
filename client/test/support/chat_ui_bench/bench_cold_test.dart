import 'package:flutter_test/flutter_test.dart';

import 'bench.dart';
import 'transcript.dart';

void main() {
  testWidgets('cold render records one sample per repeat', (tester) async {
    final bench = ChatBench(tester)..prepareView();
    final transcript = ChatBenchTranscript()
      ..userTurn('hi')
      ..assistantMarkdown(chars: 200);

    await bench.measureCold(transcript, repeats: 2);
    final report = bench.finish();
    final scenarios = report.toJson()['scenarios'] as List<Object?>;
    final scenario = scenarios.single as Map<String, Object?>;

    expect(scenario['id'], 'cold_render');
    expect(scenario['samples'], hasLength(2));
    for (final sample in scenario['samples'] as List<Object?>) {
      expect((sample as Map<String, Object?>)['builds'], greaterThan(0));
    }
  });
}
