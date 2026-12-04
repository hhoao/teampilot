import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'report.dart';
import 'result.dart';
import 'transcript.dart';

/// Fluent runner: prepare the view, run scenarios, then [finish] for a report.
class ChatBench {
  ChatBench(this.tester);

  final WidgetTester tester;

  final List<BenchScenarioResult> _results = <BenchScenarioResult>[];
  RebuildDirtyWidgetCallback? _previousHook;
  int _builds = 0;
  bool _hooked = false;
  ExternalStoreAiThreadRuntime? _runtime;
  BenchReport? _finished;

  void prepareView({double width = 600, double height = 400}) {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> measureCold(
    ChatBenchTranscript transcript, {
    int repeats = 3,
  }) async {
    _hookBuilds();
    final params = <String, Object?>{
      'turns': transcript.messages.length,
      'repeats': repeats,
    };
    final samples = <BenchSample>[];
    try {
      for (var run = 0; run < repeats; run++) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        final runtime = ExternalStoreAiThreadRuntime()
          ..setMessages(transcript.messages);
        final before = _builds;
        final stopwatch = Stopwatch()..start();
        await tester.pumpWidget(ChatBenchHarness(runtime: runtime));
        stopwatch.stop();

        samples.add(
          BenchSample(
            run: run,
            us: stopwatch.elapsedMicroseconds,
            builds: _builds - before,
          ),
        );
        await tester.pump();
      }
    } on Object catch (error) {
      _results.add(
        BenchScenarioResult.samples(
          id: 'cold_render',
          params: params,
          samples: samples,
          error: '$error',
        ),
      );
      rethrow;
    }

    _results.add(
      BenchScenarioResult.samples(
        id: 'cold_render',
        params: params,
        samples: samples,
      ),
    );
  }

  BenchReport finish({List<String> extraNotes = const <String>[]}) {
    final finished = _finished;
    if (finished != null) return finished;
    _unhookBuilds();
    final report = BenchReport(
      scenarios: List.unmodifiable(_results),
      extraNotes: extraNotes,
    );
    _finished = report;
    return report;
  }

  void dispose() => _unhookBuilds();

  void _hookBuilds() {
    if (_hooked) return;
    _previousHook = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
      _previousHook?.call(element, builtOnce);
      _builds++;
    };
    _hooked = true;
    addTearDown(_unhookBuilds);
  }

  void _unhookBuilds() {
    if (!_hooked) return;
    debugOnRebuildDirtyWidget = _previousHook;
    _hooked = false;
  }
}
