import 'package:flutter_test/flutter_test.dart';

import 'bench.dart';
import 'transcript.dart';

void main() {
  testWidgets('stream records one frame per prefix and ends at full length', (
    tester,
  ) async {
    final bench = ChatBench(tester)..prepareView();
    final transcript = ChatBenchTranscript()
      ..userTurn('hi')
      ..assistantMarkdown(chars: 400, initialText: '');

    await bench.measureStream(transcript, prefixes: 4, stepMs: 80);
    final report = bench.finish();
    final scenarios = report.toJson()['scenarios'] as List<Object?>;
    final scenario = scenarios.single as Map<String, Object?>;
    final frames = scenario['frames'] as List<Object?>;

    expect(scenario['id'], 'stream_append');
    expect(frames, hasLength(4));
    expect((frames.last as Map<String, Object?>)['chars'], 400);
    expect(
      (scenario['summary'] as Map<String, Object?>)['compileFrames'],
      greaterThan(0),
    );
  });
}
