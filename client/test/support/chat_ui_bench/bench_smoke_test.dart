import 'package:flutter_test/flutter_test.dart';

import 'bench.dart';
import 'transcript.dart';

void main() {
  testWidgets('smoke: all scenarios emit the required schema keys', (
    tester,
  ) async {
    final bench = ChatBench(tester)..prepareView();
    final transcript = ChatBenchTranscript()
      ..userTurn('hello')
      ..assistantMarkdown(chars: 120);

    await bench.measureCold(transcript, repeats: 1);
    await bench.measureStream(transcript, prefixes: 2, stepMs: 80, warmupSteps: 1);
    await bench.measureChain(
      transcript..toolChain(tools: 2),
      expanded: false,
      prefixes: 2,
      stepMs: 80,
      warmupSteps: 1,
    );

    final json = bench.finish().toJson();
    expect(json['schema'], 'chat_ui_bench/1');
    final scenarios = json['scenarios'] as List<Object?>;
    expect(scenarios, hasLength(3));
    for (final scenario in scenarios) {
      final map = scenario as Map<String, Object?>;
      expect(map['id'], isA<String>());
      expect(map['params'], isA<Map<String, Object?>>());
      expect(map['summary'], isA<Map<String, Object?>>());
      final frames = map['frames'] as List<Object?>?;
      final samples = map['samples'] as List<Object?>?;
      expect(frames != null || samples != null, isTrue);
    }
  });
}
