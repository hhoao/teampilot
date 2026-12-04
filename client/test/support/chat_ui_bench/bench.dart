import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:tp_markdown/tp_markdown.dart';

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
  double _width = 600;
  double _height = 400;
  double _dpr = 1;

  void prepareView({double width = 600, double height = 400}) {
    _width = width;
    _height = height;
    _dpr = 1;
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = _dpr;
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
      // One discarded warmup mount so text layout and font caches are warm
      // before timing, without polluting the samples.
      _runtime = ExternalStoreAiThreadRuntime()
        ..setMessages(transcript.messages);
      await tester.pumpWidget(
        ChatBenchHarness(runtime: _runtime!, width: _width, height: _height),
      );
      await tester.pump();
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      for (var run = 0; run < repeats; run++) {
        // Clear the markdown LRU so every sample pays cold compilation.
        clearMessageContentCache();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        _runtime = ExternalStoreAiThreadRuntime()
          ..setMessages(transcript.messages);
        final before = _builds;
        final stopwatch = Stopwatch()..start();
        await tester.pumpWidget(
          ChatBenchHarness(runtime: _runtime!, width: _width, height: _height),
        );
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

  Future<void> measureStream(
    ChatBenchTranscript transcript, {
    int prefixes = 5,
    int stepMs = 16,
    int warmupSteps = 5,
  }) async {
    _hookBuilds();
    final full = transcript.streamText;
    if (full.isEmpty) {
      throw StateError('ChatBenchTranscript has no non-empty stream text');
    }

    await _mount(transcript, SessionHistoryLiveChrome.running, '');
    final params = <String, Object?>{
      'baseTurns': transcript.messages.length - 1,
      'prefixes': prefixes,
      'totalChars': full.length,
      'stepMs': stepMs,
    };
    final frames = <BenchFrame>[];
    try {
      await _appendFrames(
        transcript,
        frames,
        full: full,
        prefixes: prefixes,
        stepMs: stepMs,
        warmupSteps: warmupSteps,
        resetToEmpty: true,
      );
    } on Object catch (error) {
      _results.add(
        BenchScenarioResult.frames(
          id: 'stream_append',
          params: params,
          frames: frames,
          error: '$error',
        ),
      );
      rethrow;
    }

    _results.add(
      BenchScenarioResult.frames(
        id: 'stream_append',
        params: params,
        frames: frames,
      ),
    );
  }

  Future<void> measureChain(
    ChatBenchTranscript transcript, {
    required bool expanded,
    int prefixes = 5,
    int stepMs = 16,
    int warmupSteps = 3,
  }) async {
    _hookBuilds();
    final full = transcript.streamText;
    if (full.isEmpty) {
      throw StateError('ChatBenchTranscript has no non-empty stream text');
    }
    final liveChrome = expanded
        ? SessionHistoryLiveChrome.running
        : SessionHistoryLiveChrome.none;

    await _mount(transcript, liveChrome, full);
    final id = expanded ? 'tool_chain_expanded' : 'tool_chain_collapsed';
    final params = <String, Object?>{
      'tools': transcript.messages.last.parts
          .whereType<AiToolCallPart>()
          .length,
      'prefixes': prefixes,
      'stepMs': stepMs,
    };
    final frames = <BenchFrame>[];
    try {
      await _appendFrames(
        transcript,
        frames,
        full: full,
        prefixes: prefixes,
        stepMs: stepMs,
        warmupSteps: warmupSteps,
      );
    } on Object catch (error) {
      _results.add(
        BenchScenarioResult.frames(
          id: id,
          params: params,
          frames: frames,
          error: '$error',
        ),
      );
      rethrow;
    }

    _results.add(
      BenchScenarioResult.frames(id: id, params: params, frames: frames),
    );
  }

  /// Warms the stream tip, resets the content cache, then times [prefixes]
  /// append frames into [frames].
  ///
  /// [frames] is filled in place so a caller that records partial results on
  /// error still sees the frames completed before the failure.
  Future<void> _appendFrames(
    ChatBenchTranscript transcript,
    List<BenchFrame> frames, {
    required String full,
    required int prefixes,
    required int stepMs,
    required int warmupSteps,
    bool resetToEmpty = false,
  }) async {
    for (var i = 1; i <= warmupSteps; i++) {
      final chars = (full.length * i / (warmupSteps + 1)).floor();
      await _setTipAndPump(transcript, full.substring(0, chars), stepMs);
    }

    clearMessageContentCache();
    if (resetToEmpty) {
      await _setTipAndPump(transcript, '', stepMs);
    }

    for (var i = 0; i < prefixes; i++) {
      final chars = ((i + 1) * full.length / prefixes).floor();
      final beforeBuilds = _builds;
      final beforeCompiles = messageContentCompiles;
      final stopwatch = Stopwatch()..start();
      await _setTipAndPump(transcript, full.substring(0, chars), stepMs);
      stopwatch.stop();
      frames.add(
        BenchFrame(
          index: i,
          chars: chars,
          us: stopwatch.elapsedMicroseconds,
          builds: _builds - beforeBuilds,
          compiles: messageContentCompiles - beforeCompiles,
        ),
      );
    }
  }

  Future<void> _mount(
    ChatBenchTranscript transcript,
    SessionHistoryLiveChrome liveChrome,
    String tipText,
  ) async {
    _runtime = ExternalStoreAiThreadRuntime()
      ..setMessages(transcript.withStreamText(tipText));
    await tester.pumpWidget(
      ChatBenchHarness(
        runtime: _runtime!,
        liveChrome: liveChrome,
        width: _width,
        height: _height,
      ),
    );
    await tester.pump();
  }

  Future<void> _setTipAndPump(
    ChatBenchTranscript transcript,
    String text,
    int stepMs,
  ) async {
    _runtime!.setMessages(transcript.withStreamText(text));
    await tester.pump(Duration(milliseconds: stepMs));
  }

  BenchReport finish({List<String> extraNotes = const <String>[]}) {
    final finished = _finished;
    if (finished != null) return finished;
    _unhookBuilds();
    final report = BenchReport(
      scenarios: List.unmodifiable(_results),
      extraNotes: extraNotes,
      viewSize: <int>[_width.round(), _height.round()],
      dpr: _dpr,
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
