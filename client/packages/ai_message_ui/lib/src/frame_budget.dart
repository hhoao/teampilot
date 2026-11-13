import 'package:flutter/scheduler.dart';

/// Rolling p90 frame cost used to back off viewport window growth.
///
/// The viewport records the cost of recent frames here and only grows its
/// mounted window while [hasHeadroom] holds, so a slow device never compounds
/// jank by mounting more chunks than it can lay out in one frame.
class FrameBudget {
  FrameBudget({
    this.softBudget = const Duration(milliseconds: 12),
    this.window = 8,
  });

  /// Per-frame cost above which growth is paused.
  final Duration softBudget;

  /// Number of most recent samples that count toward [hasHeadroom].
  final int window;

  final List<int> _samplesMicros = [];

  /// Records one frame cost, dropping samples older than [window].
  void record(Duration duration) {
    _samplesMicros.add(duration.inMicroseconds);
    if (_samplesMicros.length > window) {
      _samplesMicros.removeRange(0, _samplesMicros.length - window);
    }
  }

  /// Whether the recent p90 frame cost is within [softBudget].
  ///
  /// Always true until at least three samples exist, so a cold start does not
  /// stall on a single unlucky frame.
  bool get hasHeadroom {
    if (_samplesMicros.length < 3) return true;
    final sorted = [..._samplesMicros]..sort();
    final index = ((sorted.length - 1) * 0.9).round();
    return sorted[index] <= softBudget.inMicroseconds;
  }

  /// Forgets every sample, e.g. after a resync or a window reset.
  void reset() => _samplesMicros.clear();
}

/// Feeds real frame costs from the engine into a [FrameBudget].
///
/// Callers own the lifetime: [start] once, [dispose] when the viewport goes
/// away, otherwise the callback keeps the budget alive.
class FrameTimingSampler {
  FrameTimingSampler(this.budget);

  final FrameBudget budget;

  void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      budget.record(timing.buildDuration + timing.rasterDuration);
    }
  }

  void start() => SchedulerBinding.instance.addTimingsCallback(_onTimings);

  void dispose() => SchedulerBinding.instance.removeTimingsCallback(_onTimings);
}
