/// Acceptance test for opening a session whose assistant turn is huge
/// (issue #252: a 1229-part turn took ~1466 ms to build in one frame).
///
/// This test is a *structural* acceptance test: it asserts how much the
/// viewport mounts on the open frame and that the rest arrives incrementally
/// after the fill gate opens. It deliberately makes no wall-clock assertions —
/// frame timing is machine dependent and is verified manually with the
/// profiling procedure below.
///
/// The oracle is the set of `AiPartRange`s handed to `chunkMessageBuilder`,
/// *not* `buildMessageChunks`: the slice count and the partition are checked
/// independently of the helper under test, so a regression that collapses
/// chunking back to "one chunk per turn" (the #252 shape: the whole 1229-part
/// turn mounted as a single widget) fails here instead of staying green.
///
/// Scope note: the first-frame numbers are observed *after the first layout*
/// — the tail-visible seeded window the open frame mounts under `anchorEnd` —
/// not the pre-layout cold budget (that window is covered by the viewport's
/// own unit tests).
///
/// Manual profiling acceptance (must be run on a real device in profile mode;
/// the numbers below are the target, not a result recorded by this test):
///
/// 1. Close other session tabs, open the session that contains the oversized
///    turn (issue #252 repro session `369c4e16`).
/// 2. `flutter run --profile --dart-define=PERF_DRIVER=true`, then capture a
///    trace with `dart run tool/dump_live_perf.dart`.
/// 3. `dart run tool/analyze_performance_json.dart <json> --sections
///    --tree-top 20` and confirm:
///    - the max build on the open frames is < 300 ms (target; #252 was
///      1466 ms);
///    - no single frame mounts more than one new chunk (inspect the
///      `chunkMessageBuilder` call distribution / per-frame mount count);
///    - the UI is interactive after the first frame (scroll/tap do not lose
///      input).
@Tags(['integration'])
library;

import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1229 parts in the #252 shape: one reasoning run, one tool-call run, then a
/// long text tail.
AiMessage _realisticBigMessage() {
  final parts = <AiMessagePart>[];
  for (var i = 0; i < 399; i++) {
    parts.add(AiReasoningPart(text: 'reasoning $i ' * 40));
  }
  for (var i = 0; i < 572; i++) {
    parts.add(AiToolCallPart(toolCallId: 't$i', toolName: 'Read'));
  }
  for (var i = 0; i < 258; i++) {
    parts.add(AiTextPart(text: 'prose paragraph $i ' * 20));
  }
  return AiMessage(id: 'a0', role: AiRole.assistant, parts: parts);
}

/// Nodes per slice is [kChunkTargetNodes] (24), so 1229 parts cannot legitimately
/// collapse into a handful of slices. This fixture chunks into 26 slices today;
/// 20 is far above "one chunk per turn" while loose enough to survive chunk-size
/// tuning. Deliberately *not* derived from `buildMessageChunks`.
const int _minExpectedSlices = 20;

/// The fill mounts one slice per frame (26 here) plus measurement / budget
/// backoff slack.
const int _maxFillFrames = 400;

/// Every distinct part `[start, end)` the recorded ranges cover.
int _coveredParts(Iterable<AiPartRange> ranges) {
  var total = 0;
  for (final range in {...ranges}) {
    total += range.length;
  }
  return total;
}

List<AiPartRange> _distinctSorted(Iterable<AiPartRange> ranges) {
  final slices = {...ranges}.toList();
  slices.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    return byStart != 0 ? byStart : a.end.compareTo(b.end);
  });
  return slices;
}

bool _partitionsExactly(Iterable<AiPartRange> ranges, int partsLength) {
  final slices = _distinctSorted(ranges);
  if (slices.isEmpty) return false;
  if (slices.first.start != 0 || slices.last.end != partsLength) return false;
  for (var i = 0; i < slices.length; i++) {
    if (slices[i].isEmpty) return false;
    if (i > 0 && slices[i].start != slices[i - 1].end) return false;
  }
  return true;
}

/// The ranges must tile `[0, partsLength)` with no gap, no overlap and no empty
/// slice (a missing slice fails as a gap, a duplicated one as an overlap at the
/// distinct-range level).
void _expectExactPartition(List<AiPartRange> ranges, int partsLength) {
  final slices = _distinctSorted(ranges);
  final trace = 'slices=$slices';
  expect(
    slices,
    isNotEmpty,
    reason: 'the builder never got the assistant turn',
  );
  for (final slice in slices) {
    expect(slice.isEmpty, isFalse, reason: 'empty slice mounted: $trace');
  }
  expect(slices.first.start, 0, reason: 'slices must start at part 0: $trace');
  expect(
    slices.last.end,
    partsLength,
    reason: 'slices must cover the last part: $trace',
  );
  for (var i = 1; i < slices.length; i++) {
    expect(
      slices[i].start,
      slices[i - 1].end,
      reason: 'slices must be contiguous (gap or overlap): $trace',
    );
  }
}

void main() {
  testWidgets('1229-part turn opens without mounting it whole', (tester) async {
    // Built once, outside the ValueListenableBuilder: flipping `allowFill` must
    // not hand the viewport new message objects (that would invalidate cached
    // bodies and re-invoke the builder for a rebuild production never does).
    final assistant = _realisticBigMessage();
    final partsLength = assistant.parts.length;
    final messages = <AiMessage>[
      const AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      assistant,
    ];

    final controller = ScrollController();
    final allowFill = ValueNotifier(false);
    addTearDown(controller.dispose);
    addTearDown(allowFill.dispose);

    // Every range the viewport asked to mount for the oversized turn, in call
    // order. A builder-invocation counter cannot prove "all slices mounted":
    // the user message also routes here and one slice may never mount.
    final assistantRanges = <AiPartRange>[];

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 800,
          child: SingleChildScrollView(
            controller: controller,
            child: ValueListenableBuilder<bool>(
              valueListenable: allowFill,
              builder: (_, allow, __) => VirtualThreadViewport(
                messages: messages,
                scrollController: controller,
                anchorEnd: true,
                overscan: 5,
                estimateHeight: 100,
                mountTurns: true,
                fillDataWindow: true,
                allowFill: allow,
                suppressMeasureScrollCorrection: true,
                messageBuilder: (_, m) =>
                    SizedBox(height: 100, child: Text(m.id)),
                chunkMessageBuilder: (_, m, range) {
                  if (m.id == assistant.id) assistantRanges.add(range);
                  return SizedBox(
                    height: 200,
                    child: Text('${m.id}:${range.start}'),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Open frame, observed after first layout. Route through the chunk builder
    // at all — otherwise the assertions below would be vacuous.
    expect(
      assistantRanges,
      isNotEmpty,
      reason: 'open frame mounted no slice of the oversized turn',
    );
    // Viewport + 1 chunk.
    expect(
      assistantRanges.length,
      lessThanOrEqualTo(4),
      reason:
          'open frame mounted more than viewport + 1 chunk: $assistantRanges',
    );
    // Replaces the old `built < 10` (which a whole-turn mount satisfied with 0):
    // the open frame must cover strictly less than the whole turn.
    expect(
      _coveredParts(assistantRanges),
      lessThan(partsLength),
      reason:
          'open frame mounted the whole $partsLength-part turn: $assistantRanges',
    );

    final openFrameParts = _coveredParts(assistantRanges);

    allowFill.value = true;
    for (var frame = 0; frame < _maxFillFrames; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (_partitionsExactly(assistantRanges, partsLength)) break;
    }

    final slices = _distinctSorted(assistantRanges);
    expect(
      slices.length,
      greaterThanOrEqualTo(_minExpectedSlices),
      reason:
          'chunking collapsed to ${slices.length} slice(s) for $partsLength parts; '
          'the oversized turn is mounted as one widget again (trace #252)',
    );
    _expectExactPartition(assistantRanges, partsLength);
    expect(
      assistantRanges.length,
      slices.length,
      reason: 'a slice was built more than once: $assistantRanges',
    );

    final widestSlice = slices
        .map((slice) => slice.length)
        .reduce((a, b) => a > b ? a : b);
    expect(
      widestSlice,
      lessThan(partsLength),
      reason: 'a single slice spans the whole turn: $slices',
    );

    // Filling must actually add material beyond the opened window.
    expect(
      _coveredParts(assistantRanges),
      greaterThan(openFrameParts),
      reason: 'fill gate opened but nothing else mounted',
    );
  });
}
