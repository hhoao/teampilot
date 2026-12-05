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

    await bench.measureStream(transcript, prefixes: 10, stepMs: 16);
    final report = bench.finish();
    final scenarios = report.toJson()['scenarios'] as List<Object?>;
    final scenario = scenarios.single as Map<String, Object?>;
    final frames = scenario['frames'] as List<Object?>;

    expect(scenario['id'], 'stream_append');
    expect(frames, hasLength(10));
    expect((frames.last as Map<String, Object?>)['chars'], 400);
    final compileFrames =
        (scenario['summary'] as Map<String, Object?>)['compileFrames'] as int;
    // With the 80 ms throttle engaged at a 16 ms step, only roughly every
    // fifth frame compiles. Without it every frame would compile.
    expect(compileFrames, greaterThan(0));
    expect(compileFrames, lessThan(frames.length));
  });
}
