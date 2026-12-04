import 'package:flutter_test/flutter_test.dart';

import 'bench.dart';
import 'transcript.dart';

void main() {
  testWidgets('chain records collapsed and expanded scenarios', (tester) async {
    final bench = ChatBench(tester)..prepareView();
    final transcript = ChatBenchTranscript()
      ..userTurn('go')
      ..toolChain(tools: 6);

    await bench.measureChain(
      transcript,
      expanded: false,
      prefixes: 3,
      stepMs: 80,
    );
    await bench.measureChain(
      transcript,
      expanded: true,
      prefixes: 3,
      stepMs: 80,
    );

    final scenarios = bench.finish().toJson()['scenarios'] as List<Object?>;
    final ids = [
      for (final scenario in scenarios)
        (scenario as Map<String, Object?>)['id'],
    ];

    expect(ids, ['tool_chain_collapsed', 'tool_chain_expanded']);
    for (final scenario in scenarios) {
      final map = scenario as Map<String, Object?>;
      expect(map['frames'], hasLength(3));
    }
  });
}
