import 'package:flutter_test/flutter_test.dart';

import 'result.dart';

void main() {
  test('frame growth is last over first', () {
    final summary = BenchFrameSummary.of(const [
      BenchFrame(index: 0, chars: 10, us: 100, builds: 2, compiles: 1),
      BenchFrame(index: 1, chars: 20, us: 400, builds: 2, compiles: 1),
    ]);
    expect(summary['growth'], 4.0);
    expect(summary['firstUs'], 100);
    expect(summary['lastUs'], 400);
    expect(summary['compileFrames'], 2);
  });

  test('growth is null when the first frame took zero microseconds', () {
    final summary = BenchFrameSummary.of(const [
      BenchFrame(index: 0, chars: 0, us: 0, builds: 1, compiles: 0),
      BenchFrame(index: 1, chars: 10, us: 50, builds: 1, compiles: 1),
    ]);
    expect(summary['growth'], isNull);
  });

  test('sample summary reports median and range', () {
    final summary = BenchSampleSummary.of(const [
      BenchSample(run: 0, us: 300, builds: 10),
      BenchSample(run: 1, us: 100, builds: 10),
      BenchSample(run: 2, us: 200, builds: 10),
    ]);
    expect(summary['medianUs'], 200);
    expect(summary['minUs'], 100);
    expect(summary['maxUs'], 300);
  });

  test('scenario JSON carries id, params, payload and summary', () {
    final result = BenchScenarioResult.samples(
      id: 'cold_render',
      params: const {'turns': 2},
      samples: const [BenchSample(run: 0, us: 100, builds: 5)],
    );
    final json = result.toJson();
    expect(json['id'], 'cold_render');
    expect(json['params'], {'turns': 2});
    expect(json['samples'], hasLength(1));
    expect((json['summary'] as Map)['medianUs'], 100);
    expect(json.containsKey('frames'), isFalse);
  });
}
