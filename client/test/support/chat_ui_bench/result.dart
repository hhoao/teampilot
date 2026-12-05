/// One timed frame of a streaming or chain scenario.
class BenchFrame {
  const BenchFrame({
    required this.index,
    required this.chars,
    required this.us,
    required this.builds,
    required this.compiles,
  });

  final int index;
  final int chars;
  final int us;
  final int builds;
  final int compiles;

  Map<String, Object?> toJson() => <String, Object?>{
    'i': index,
    'chars': chars,
    'us': us,
    'builds': builds,
    'compiles': compiles,
  };
}

/// One timed run of a cold-render scenario.
class BenchSample {
  const BenchSample({required this.run, required this.us, required this.builds});

  final int run;
  final int us;
  final int builds;

  Map<String, Object?> toJson() => <String, Object?>{
    'run': run,
    'us': us,
    'builds': builds,
  };
}

class BenchFrameSummary {
  static Map<String, Object?> of(List<BenchFrame> frames) {
    if (frames.isEmpty) {
      return const <String, Object?>{
        'firstUs': 0,
        'lastUs': 0,
        'medianUs': 0,
        'p95Us': 0,
        'growth': null,
        'compileFrames': 0,
      };
    }
    final sorted = frames.map((f) => f.us).toList()..sort();
    final first = frames.first.us;
    final last = frames.last.us;
    return <String, Object?>{
      'firstUs': first,
      'lastUs': last,
      'medianUs': _median(sorted),
      'p95Us': sorted[((sorted.length - 1) * 0.95).round()],
      'growth': first == 0 ? null : last / first,
      'compileFrames': frames.where((f) => f.compiles > 0).length,
    };
  }
}

class BenchSampleSummary {
  static Map<String, Object?> of(List<BenchSample> samples) {
    if (samples.isEmpty) {
      return const <String, Object?>{'medianUs': 0, 'minUs': 0, 'maxUs': 0};
    }
    final sorted = samples.map((s) => s.us).toList()..sort();
    return <String, Object?>{
      'medianUs': _median(sorted),
      'minUs': sorted.first,
      'maxUs': sorted.last,
    };
  }
}

/// One scenario's payload plus its derived summary.
class BenchScenarioResult {
  const BenchScenarioResult._({
    required this.id,
    required this.params,
    required this.frames,
    required this.samples,
    required this.error,
  });

  factory BenchScenarioResult.frames({
    required String id,
    required Map<String, Object?> params,
    required List<BenchFrame> frames,
    String? error,
  }) => BenchScenarioResult._(
    id: id,
    params: params,
    frames: frames,
    samples: null,
    error: error,
  );

  factory BenchScenarioResult.samples({
    required String id,
    required Map<String, Object?> params,
    required List<BenchSample> samples,
    String? error,
  }) => BenchScenarioResult._(
    id: id,
    params: params,
    frames: null,
    samples: samples,
    error: error,
  );

  final String id;
  final Map<String, Object?> params;
  final List<BenchFrame>? frames;
  final List<BenchSample>? samples;
  final String? error;

  Map<String, Object?> toJson() {
    final payload = frames != null
        ? <String, Object?>{
            'frames': <Object?>[for (final f in frames!) f.toJson()],
            'summary': BenchFrameSummary.of(frames!),
          }
        : <String, Object?>{
            'samples': <Object?>[for (final s in samples!) s.toJson()],
            'summary': BenchSampleSummary.of(samples!),
          };
    return <String, Object?>{
      'id': id,
      'params': params,
      ...payload,
      if (error != null) 'error': error,
    };
  }
}

int _median(List<int> sorted) {
  if (sorted.isEmpty) return 0;
  final middle = sorted.length ~/ 2;
  if (sorted.length.isOdd) return sorted[middle];
  return ((sorted[middle - 1] + sorted[middle]) / 2).round();
}
