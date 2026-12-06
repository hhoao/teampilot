/// Acceptance test for opening a session whose assistant turn is huge
/// (issue #252: a 1229-part turn took ~1466 ms to build in one frame).
///
/// This test is a *structural* acceptance test: it asserts how much the
/// viewport mounts on the open frame and that the rest arrives incrementally
/// as the reader scrolls. It deliberately makes no wall-clock assertions —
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

/// Reasoning parts in the unsplittable tail run of [_tailReasoningBigMessage].
const int _tailReasoningParts = 300;

/// Prose first, then one long reasoning run at the very end. `groupMessageParts`
/// folds the run into a single chain node, so the cut rule never lands inside
/// it: the run counts once toward the node/height budget but contributes all of
/// its parts to the final slice (the "CoT never splits" residual documented in
/// the design doc).
AiMessage _tailReasoningBigMessage() {
  final parts = <AiMessagePart>[];
  for (var i = 0; i < 900; i++) {
    parts.add(AiTextPart(text: 'prose paragraph $i ' * 20));
  }
  for (var i = 0; i < _tailReasoningParts; i++) {
    parts.add(AiReasoningPart(text: 'tail reasoning $i ' * 40));
  }
  return AiMessage(id: 'a2', role: AiRole.assistant, parts: parts);
}

/// Nodes per slice is [kChunkTargetNodes] (12), so 1229 parts cannot legitimately
/// collapse into a handful of slices. This fixture chunks into 26 slices today;
/// 20 is far above "one chunk per turn" while loose enough to survive chunk-size
/// tuning. Deliberately *not* derived from `buildMessageChunks`.
const int _minExpectedSlices = 20;

/// Scrolling mounts at most one cold slice of prefetch per frame on top of the
/// visible window, so walking the whole message from the opened window takes
/// roughly one frame per slice.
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

/// Mounts the open harness (one user turn + [assistant]) and returns every
/// range the chunk builder was handed for [assistant], in call order.
///
/// The messages are built once outside the [ValueListenableBuilder]: flipping
/// `allowFill` must not hand the viewport new message objects (that would
/// invalidate cached bodies and re-invoke the builder for a rebuild production
/// never does).
///
/// [pinned] models the host's stick-to-end pin ([suppressMeasureScrollCorrection]
/// stays true until the user scrolls). Flipping it to false is the user's first
/// scroll releasing the pin — the only regime where the fill advances.
Future<List<AiPartRange>> _pumpOpenHarness(
  WidgetTester tester,
  AiMessage assistant, {
  required ScrollController controller,
  required ValueNotifier<bool> allowFill,
  ValueNotifier<bool>? pinned,
}) async {
  // A builder-invocation counter cannot prove "all slices mounted": the user
  // message also routes here and one slice may never mount.
  final assistantRanges = <AiPartRange>[];
  final messages = <AiMessage>[
    const AiMessage(
      id: 'u0',
      role: AiRole.user,
      parts: [AiTextPart(text: 'hi')],
    ),
    assistant,
  ];
  final listenable = pinned == null
      ? allowFill
      : Listenable.merge([allowFill, pinned]);

  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox(
        height: 800,
        child: SingleChildScrollView(
          controller: controller,
          child: ListenableBuilder(
            listenable: listenable,
            builder: (_, __) => VirtualThreadViewport(
              entries: [for (final m in messages) MessageEntry(m)],
              scrollController: controller,
              anchorEnd: true,
              overscan: 5,
              estimateHeight: 100,
              mountTurns: true,
              fillDataWindow: true,
              allowFill: allowFill.value,
              suppressMeasureScrollCorrection: pinned?.value ?? true,
              entryBuilder: (_, e) => SizedBox(height: 100, child: Text(e.id)),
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
  return assistantRanges;
}

/// Scrolls through the message until [ranges] tile it.
///
/// Chunked mode mounts the visible window plus at most one cold slice of
/// prefetch per frame; it deliberately does not fill the whole data window in
/// the background, so the rest of an oversized turn arrives as the reader
/// scrolls.
Future<void> _fillByScrolling(
  WidgetTester tester, {
  required List<AiPartRange> ranges,
  required int partsLength,
}) async {
  final gesture = await tester.startGesture(const Offset(300, 400));
  await gesture.moveBy(const Offset(0, -40));
  await tester.pump();
  for (var frame = 0; frame < _maxFillFrames; frame++) {
    await gesture.moveBy(const Offset(0, -200));
    await tester.pump(const Duration(milliseconds: 16));
    if (_partitionsExactly(ranges, partsLength)) break;
  }
  await gesture.up();
  await tester.pump();
}

void main() {
  testWidgets('1229-part turn opens without mounting it whole', (tester) async {
    final assistant = _realisticBigMessage();
    final partsLength = assistant.parts.length;

    final controller = ScrollController();
    final allowFill = ValueNotifier(false);
    final pinned = ValueNotifier(true);
    addTearDown(controller.dispose);
    addTearDown(allowFill.dispose);
    addTearDown(pinned.dispose);

    final assistantRanges = await _pumpOpenHarness(
      tester,
      assistant,
      controller: controller,
      allowFill: allowFill,
      pinned: pinned,
    );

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

    // The gate opens while the thread is still pinned: nothing may mount, or
    // the post-paint re-pin paints a shifted frame (the open bounce).
    allowFill.value = true;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      _coveredParts(assistantRanges),
      openFrameParts,
      reason: 'the pinned open filled above the viewport: $assistantRanges',
    );

    // The user's first scroll releases the pin and wakes the fill. The open
    // ranges stay logged: those slices keep their cached bodies and are not
    // rebuilt when the fill walks back over them.
    pinned.value = false;
    await _fillByScrolling(
      tester,
      ranges: assistantRanges,
      partsLength: partsLength,
    );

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

  testWidgets('a turn ending in one long reasoning run keeps the run whole', (
    tester,
  ) async {
    final assistant = _tailReasoningBigMessage();
    final partsLength = assistant.parts.length;
    final tailStart = partsLength - _tailReasoningParts;

    final controller = ScrollController();
    final allowFill = ValueNotifier(false);
    final pinned = ValueNotifier(true);
    addTearDown(controller.dispose);
    addTearDown(allowFill.dispose);
    addTearDown(pinned.dispose);

    final assistantRanges = await _pumpOpenHarness(
      tester,
      assistant,
      controller: controller,
      allowFill: allowFill,
      pinned: pinned,
    );

    // The open frame stays bounded here too (viewport + 1 chunk): the tail run
    // is a single collapsed chain node, so the anchored tail window is cheap.
    expect(
      assistantRanges,
      isNotEmpty,
      reason: 'open frame mounted no slice of the oversized turn',
    );
    expect(
      assistantRanges.length,
      lessThanOrEqualTo(4),
      reason:
          'open frame mounted more than viewport + 1 chunk: $assistantRanges',
    );

    // Pinned at the end: the tail window stops mounting until a real scroll.
    final openFrameParts = _coveredParts(assistantRanges);
    allowFill.value = true;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      _coveredParts(assistantRanges),
      openFrameParts,
      reason: 'the pinned open filled above the viewport: $assistantRanges',
    );

    pinned.value = false;
    await _fillByScrolling(
      tester,
      ranges: assistantRanges,
      partsLength: partsLength,
    );

    final slices = _distinctSorted(assistantRanges);
    expect(
      slices.length,
      greaterThanOrEqualTo(_minExpectedSlices),
      reason:
          'chunking collapsed to ${slices.length} slice(s) for $partsLength parts',
    );
    _expectExactPartition(assistantRanges, partsLength);

    // The documented residual, asserted as a shape rather than a size: the
    // final slice ends at the last part and no boundary falls inside the
    // reasoning run, i.e. the run is carried whole by one slice. Only the
    // collapsed node (header) is bounded per frame — the run itself is
    // ~300 parts and is deliberately *not* asserted to be small.
    expect(
      slices.last.end,
      partsLength,
      reason: 'the final slice must end at the last part: $slices',
    );
    expect(
      slices.where((s) => s.start > tailStart && s.start < partsLength),
      isEmpty,
      reason: 'the reasoning run was split across slices: $slices',
    );
    expect(
      partsLength - slices.last.start,
      greaterThanOrEqualTo(_tailReasoningParts),
      reason: 'the final slice must carry the whole reasoning run: $slices',
    );
  });
}
