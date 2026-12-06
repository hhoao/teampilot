import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AiMessage _user(String id) => AiMessage(
  id: id,
  role: AiRole.user,
  parts: [AiTextPart(text: id)],
);

AiMessage _bigAssistant(String id, int parts) => AiMessage(
  id: id,
  role: AiRole.assistant,
  parts: [for (var i = 0; i < parts; i++) AiTextPart(text: 't$i')],
);

class _ChunkLog {
  final List<String> built = [];
}

Widget _harness({
  required List<AiMessage> messages,
  required ScrollController controller,
  required _ChunkLog log,
  required ValueNotifier<bool> allowFill,
  bool anchorEnd = false,
  bool mountTurns = true,
  bool retainMountedTurns = false,
  bool? stickToEnd,
  int? chunkTargetNodes,
  AiToolCallFoldPredicate? shouldFold,
  void Function(TurnVisibleRange)? onVisibleRange,
  String? revealMessageId,
  int revealEpoch = 0,
  void Function(double)? onRevealOffset,
  double chunkHeight = 400,
  double estimateHeight = 100,
  double viewportHeight = 400,
}) {
  return MaterialApp(
    // [Align] keeps the route's tight screen constraints from overriding the
    // 400px viewport (a root SizedBox would be stretched to the test surface).
    home: Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        height: viewportHeight,
        child: SingleChildScrollView(
          controller: controller,
          child: ValueListenableBuilder<bool>(
            valueListenable: allowFill,
            builder: (_, allow, __) => VirtualThreadViewport(
              entries: [for (final m in messages) MessageEntry(m)],
              scrollController: controller,
              anchorEnd: anchorEnd,
              overscan: 5,
              estimateHeight: estimateHeight,
              mountTurns: mountTurns,
              fillDataWindow: true,
              retainMountedTurns: retainMountedTurns,
              allowFill: allow,
              chunkTargetNodes: chunkTargetNodes ?? kChunkTargetNodes,
              shouldFold: shouldFold,
              // Same open regime as the host: keep the offset at the anchored
              // end until the first user scroll releases the stick.
              suppressMeasureScrollCorrection: stickToEnd ?? anchorEnd,
              revealMessageId: revealMessageId,
              revealEpoch: revealEpoch,
              onRevealOffset: onRevealOffset,
              onVisibleRange: onVisibleRange,
              entryBuilder: (_, e) =>
                  SizedBox(height: 100, child: Text('whole-${e.id}')),
              chunkMessageBuilder: (_, m, range) {
                final key = '${m.id}#${range.start}';
                log.built.add(key);
                return SizedBox(
                  height: chunkHeight,
                  width: double.infinity,
                  child: Text(key, key: ValueKey('chunk-$key')),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('open mounts only the anchored tail chunks', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    await tester.pumpWidget(
      _harness(
        messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
        controller: controller,
        log: log,
        allowFill: allowFill,
        anchorEnd: true,
      ),
    );
    await tester.pump();

    expect(log.built.length, lessThanOrEqualTo(4));
    expect(
      find.byKey(const ValueKey('chunk-a0#0'), skipOffstage: false),
      findsNothing,
    );
    expect(log.built.any((k) => k.startsWith('a0#')), isTrue);
  });

  testWidgets('a pinned open never mounts slices at rest', (tester) async {
    // Short parts put every slice's estimate far below its 400 px body, so a
    // single background mount would grow the document above the viewport and
    // paint a frame at a shifted offset (the reported open bounce).
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(true);
    await tester.pumpWidget(
      _harness(
        messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
        controller: controller,
        log: log,
        allowFill: allowFill,
        anchorEnd: true,
        chunkTargetNodes: 2,
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final settled = log.built.length;
    expect(settled, lessThanOrEqualTo(6));
    // No overscan ring above the visible tail: the head slice is not mounted.
    expect(log.built, isNot(contains('a0#0')));

    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      log.built.length,
      settled,
      reason: 'the pinned open kept filling above the viewport: ${log.built}',
    );
  });

  testWidgets('fill stays closed at rest, then advances while scrolling', (
    tester,
  ) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    await tester.pumpWidget(
      _harness(
        messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
        controller: controller,
        log: log,
        allowFill: allowFill,
        stickToEnd: false,
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    // Cold anchored window, then the head window once pixels are known.
    final closed = log.built.length;
    expect(closed, lessThanOrEqualTo(8));

    // Gate open but nothing is moving: the overscan ring mounts once, then the
    // window must stop growing — background fill here measures slices offscreen
    // while the reader sits still.
    allowFill.value = true;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final armed = log.built.length;
    expect(armed, lessThanOrEqualTo(closed + 10));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(log.built.length, armed);

    // A real scroll is the signal that background growth is safe.
    final gesture = await tester.startGesture(const Offset(300, 300));
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      await gesture.moveBy(const Offset(0, -2));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    expect(log.built.length, greaterThan(armed));
    expect(log.built.any((k) => k == 'a0#0'), isTrue);
  });

  testWidgets('arming the fill gate adds at most one unmeasured slice', (
    tester,
  ) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    await tester.pumpWidget(
      _harness(
        messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
        controller: controller,
        log: log,
        allowFill: allowFill,
        stickToEnd: false,
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final closed = log.built.length;

    // Arming fills the overscan ring below the viewport, but a ring of cold
    // slices must not land in one frame: each sliced chunk is only measured
    // post-frame, so mounting the whole ring in one build pays all of their
    // layout before paint. The fill walks measured slices freely and spreads
    // cold ones one per frame.
    allowFill.value = true;
    var previous = log.built.length;
    var maxPerFrame = 0;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final added = log.built.length - previous;
      if (added > maxPerFrame) maxPerFrame = added;
      previous = log.built.length;
    }
    expect(
      log.built.length,
      greaterThan(closed),
      reason: 'arming the gate mounted nothing',
    );
    expect(
      maxPerFrame,
      lessThanOrEqualTo(2),
      reason:
          'one frame mounted $maxPerFrame slices: ${log.built.sublist(closed)}',
    );
  });

  testWidgets('a far jump with the gate shut mounts only the new window', (
    tester,
  ) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    final messages = [_user('u0'), _bigAssistant('a0', 3000), _user('u1')];
    await tester.pumpWidget(
      _harness(
        messages: messages,
        controller: controller,
        log: log,
        allowFill: allowFill,
        stickToEnd: false,
      ),
    );
    await tester.pump();
    await tester.pump();

    // Opened at the head with the fill gate shut: a bounded window.
    final opened = log.built.length;
    expect(opened, lessThanOrEqualTo(4));

    // A scrollbar drag / chat-find reveal jump to the far end: the ideal
    // window is ~120 chunks away from the retained one, so retaining it would
    // mount every chunk in between in this single frame.
    final maxExtent = controller.position.maxScrollExtent;
    expect(maxExtent, greaterThan(0));
    controller.jumpTo(maxExtent);
    await tester.pump();
    await tester.pump();

    final jumped = log.built.length - opened;
    expect(
      jumped,
      lessThanOrEqualTo(4),
      reason:
          'a far jump mounted $jumped chunk bodies; the old window was '
          'unioned in instead of dropped',
    );
    expect(log.built.last, startsWith('u1'));
  });

  testWidgets('a granularity change re-renders the slices it moves', (
    tester,
  ) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    final messages = [_user('u0'), _bigAssistant('a0', 100)];
    Widget build(int targetNodes) => _harness(
      messages: messages,
      controller: controller,
      log: log,
      allowFill: allowFill,
      chunkTargetNodes: targetNodes,
    );
    await tester.pumpWidget(build(4));
    await tester.pump();
    expect(log.built, contains('a0#0'));

    // Coarser target: slice 0 keeps its id but covers fewer parts. Without a
    // rebuild the cached body would keep rendering the old range.
    log.built.clear();
    await tester.pumpWidget(build(2));
    await tester.pump();
    expect(log.built, contains('a0#0'));
  });

  testWidgets('visible range reports logical turn indices', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    final ranges = <TurnVisibleRange>[];
    await tester.pumpWidget(
      _harness(
        messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
        controller: controller,
        log: log,
        allowFill: allowFill,
        anchorEnd: true,
        onVisibleRange: ranges.add,
      ),
    );
    await tester.pump();
    expect(ranges, isNotEmpty);
    expect(ranges.last.firstIndex, 1);
    expect(ranges.last.lastIndex, 1);

    // The host releases the stick-to-end regime on the first user scroll;
    // a programmatic jump is that moment here.
    await tester.pumpWidget(
      _harness(
        messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
        controller: controller,
        log: log,
        allowFill: allowFill,
        anchorEnd: true,
        stickToEnd: false,
        onVisibleRange: ranges.add,
      ),
    );
    controller.jumpTo(0);
    await tester.pump();
    await tester.pump();
    expect(ranges.last.firstIndex, 0);
  });

  testWidgets('reveal targets the first chunk of the message', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    final offsets = <double>[];
    Widget build(int epoch) => _harness(
      messages: [_user('u0'), _bigAssistant('a0', 300), _user('u1')],
      controller: controller,
      log: log,
      allowFill: allowFill,
      anchorEnd: true,
      revealMessageId: 'a0',
      revealEpoch: epoch,
      onRevealOffset: offsets.add,
    );
    await tester.pumpWidget(build(0));
    await tester.pump();
    await tester.pumpWidget(build(1));
    await tester.pump();
    expect(offsets, isNotEmpty);
    expect(offsets.last, greaterThan(0));
  });

  // The host renders unfolded categories as individual tool cards. Without the
  // predicate the viewport would group them the way it folds everything and
  // mount the whole run in one slice.
  testWidgets('the host fold predicate reaches the chunker', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(false);
    await tester.pumpWidget(
      _harness(
        messages: [
          _user('u0'),
          AiMessage(
            id: 'a0',
            role: AiRole.assistant,
            parts: [
              for (var i = 0; i < 120; i++)
                AiToolCallPart(
                  toolCallId: 't$i',
                  toolName: 'Task',
                  category: AiToolCallCategory.subagent,
                ),
            ],
          ),
        ],
        controller: controller,
        log: log,
        allowFill: allowFill,
        anchorEnd: true,
        shouldFold: (part) => part.category != AiToolCallCategory.subagent,
      ),
    );
    await tester.pump();

    // Opening at the end mounts the tail slices; a folded run would be a single
    // slice covering all 120 parts.
    final a0Starts = {
      for (final key in log.built)
        if (key.startsWith('a0#'))
          int.parse(key.split('#')[1]),
    };
    expect(
      a0Starts.length,
      greaterThan(1),
      reason: 'the unfolded run mounted as one slice: ${log.built}',
    );
  });

  // A streaming message is re-parsed every token, so every slice of the tip
  // turn sees a new turn identity. Keying bodies per turn rebuilt every mounted
  // slice per token; keying them per slice content lets the untouched slices
  // keep their widget and only the growing tail rebuild.
  testWidgets('streaming growth rebuilds only the growing tail slice', (
    tester,
  ) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(true);

    // 24 parts at the default 12 nodes per slice → two slices [0,12) and
    // [12,24). A tall viewport keeps both mounted, so the window is stable.
    AiMessage assistant(String tail) => AiMessage(
      id: 'a0',
      role: AiRole.assistant,
      parts: [
        for (var i = 0; i < 23; i++) AiTextPart(text: 't$i'),
        AiTextPart(text: tail),
      ],
    );

    Widget build(String tail) => _harness(
      messages: [_user('u0'), assistant(tail)],
      controller: controller,
      log: log,
      allowFill: allowFill,
      chunkHeight: 40,
      estimateHeight: 40,
      viewportHeight: 2000,
    );

    await tester.pumpWidget(build('tail'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final mounted = log.built.where((k) => k.startsWith('a0#')).toSet();
    expect(
      mounted,
      containsAll(<String>['a0#0', 'a0#12']),
      reason: 'mounted $mounted',
    );

    log.built.clear();
    // Append to the trailing text part — the only content change.
    await tester.pumpWidget(build('tail grows'));
    await tester.pump();
    await tester.pump();

    final rebuilt = log.built.where((k) => k.startsWith('a0#')).toSet();
    expect(
      rebuilt,
      {'a0#12'},
      reason: 'streaming growth rebuilt earlier slices too: $rebuilt',
    );
  });

  testWidgets('editing a middle part rebuilds only that slice', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(true);

    AiMessage assistant(String part6) => AiMessage(
      id: 'a0',
      role: AiRole.assistant,
      parts: [
        for (var i = 0; i < 24; i++)
          AiTextPart(text: i == 6 ? part6 : 't$i'),
      ],
    );

    Widget build(String part6) => _harness(
      messages: [_user('u0'), assistant(part6)],
      controller: controller,
      log: log,
      allowFill: allowFill,
      chunkHeight: 40,
      estimateHeight: 40,
      viewportHeight: 2000,
    );

    await tester.pumpWidget(build('t6'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final mounted = log.built.where((k) => k.startsWith('a0#')).toSet();
    expect(mounted, containsAll(<String>['a0#0', 'a0#12']));

    log.built.clear();
    // A non-append edit re-splits the message, but only the edited slice's
    // content changed; the tail keeps its body.
    await tester.pumpWidget(build('t6 changed'));
    await tester.pump();
    await tester.pump();

    final rebuilt = log.built.where((k) => k.startsWith('a0#')).toSet();
    expect(
      rebuilt,
      {'a0#0'},
      reason: 'a middle edit rebuilt unrelated slices: $rebuilt',
    );
  });

  testWidgets('a status change rebuilds the message slices', (tester) async {
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(true);

    AiMessage assistant(AiMessageStatus status) => AiMessage(
      id: 'a0',
      role: AiRole.assistant,
      status: status,
      parts: [for (var i = 0; i < 24; i++) AiTextPart(text: 't$i')],
    );

    Widget build(AiMessageStatus status) => _harness(
      messages: [_user('u0'), assistant(status)],
      controller: controller,
      log: log,
      allowFill: allowFill,
      chunkHeight: 40,
      estimateHeight: 40,
      viewportHeight: 2000,
    );

    await tester.pumpWidget(build(AiMessageStatus.incomplete));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final mounted = log.built.where((k) => k.startsWith('a0#')).toSet();
    expect(mounted, containsAll(<String>['a0#0', 'a0#12']));

    log.built.clear();
    // The status styles every slice (streaming scope), so all mounted slices
    // must rebuild — the per-slice key must still fold the message status in.
    await tester.pumpWidget(build(AiMessageStatus.complete));
    await tester.pump();
    await tester.pump();

    final rebuilt = log.built.where((k) => k.startsWith('a0#')).toSet();
    expect(rebuilt, containsAll(mounted));
  });

  // Regression guard for the streaming rebuild count: with every slice of a
  // long tip message mounted, each streamed token must rebuild exactly the one
  // growing tail slice — not every mounted slice (the per-turn-key regression
  // rebuilt all of them, which is what made streaming feel heavier).
  testWidgets('each streamed token rebuilds exactly the tail slice', (
    tester,
  ) async {
    // Tall surface so the whole 10-slice message fits and every slice mounts;
    // this makes the assertion independent of windowing.
    tester.view.physicalSize = const Size(900, 9000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = ScrollController();
    addTearDown(controller.dispose);
    final log = _ChunkLog();
    final allowFill = ValueNotifier(true);
    addTearDown(allowFill.dispose);

    const parts = 120; // 10 slices at the default 12 nodes per slice
    AiMessage assistant(int extra) => AiMessage(
      id: 'a0',
      role: AiRole.assistant,
      status: AiMessageStatus.incomplete,
      parts: [
        for (var i = 0; i < parts - 1; i++) AiTextPart(text: 't$i'),
        AiTextPart(text: 'tail${'x' * extra}'),
      ],
    );

    Widget build(int extra) => _harness(
      messages: [_user('u0'), assistant(extra)],
      controller: controller,
      log: log,
      allowFill: allowFill,
      chunkHeight: 288,
      estimateHeight: 288,
      viewportHeight: 9000,
    );

    await tester.pumpWidget(build(0));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final mounted = log.built.where((k) => k.startsWith('a0#')).toSet();
    expect(mounted.length, 10, reason: 'mounted $mounted');

    for (var t = 1; t <= 10; t++) {
      log.built.clear();
      await tester.pumpWidget(build(t));
      await tester.pump();
      final rebuilt = log.built.where((k) => k.startsWith('a0#')).toList();
      expect(
        rebuilt,
        ['a0#108'],
        reason: 'token $t rebuilt $rebuilt (expected only the tail slice)',
      );
    }
  });

  testWidgets('retained window stays bounded while scrolling up', (
    tester,
  ) async {
    // Retention keeps recently passed slices mounted, but an unbounded union
    // makes every frame pay for the whole distance travelled: the mounted set
    // only ever grows, so a long upward scroll gets steadily slower (measured
    // 3 ms → 10 ms per frame over 300 frames). The buffer must stay about one
    // viewport either side of the visible window instead.
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(true);
    await tester.pumpWidget(
      _harness(
        messages: [
          for (var i = 0; i < 16; i++) ...[
            _user('u$i'),
            _bigAssistant('a$i', 36),
          ],
        ],
        controller: controller,
        log: log,
        allowFill: allowFill,
        anchorEnd: true,
        retainMountedTurns: true,
        stickToEnd: false,
      ),
    );
    await tester.pump();
    await tester.pump();

    Future<int> scrollUp(int slices) async {
      for (var i = 1; i <= slices; i++) {
        controller.jumpTo(controller.position.maxScrollExtent - 400.0 * i);
        await tester.pump();
      }
      return virtualThreadViewportDebugStats.mountedSlices;
    }

    final near = await scrollUp(3);
    final far = await scrollUp(21);
    expect(near, greaterThan(2), reason: 'nothing mounted at all');
    expect(
      far,
      lessThanOrEqualTo(near + 2),
      reason:
          'the retained window grew from $near to $far slices while scrolling '
          'up: retention is unbounded again',
    );
  });

  testWidgets('chunked retention does not stack the host overscan', (
    tester,
  ) async {
    // `overscan` counts whole turns; in chunked mode one turn is several
    // slices, so mounting `overscan` slices below the window keeps multiple
    // viewports of live markdown around. Retention already holds a viewport on
    // that side, so the two must not add up: every mounted slice costs layout
    // and paint on every frame even when nothing changes.
    final controller = ScrollController();
    final log = _ChunkLog();
    final allowFill = ValueNotifier(true);
    await tester.pumpWidget(
      _harness(
        messages: [
          for (var i = 0; i < 16; i++) ...[
            _user('u$i'),
            _bigAssistant('a$i', 36),
          ],
        ],
        controller: controller,
        log: log,
        allowFill: allowFill,
        anchorEnd: true,
        retainMountedTurns: true,
        stickToEnd: false,
        // Host value: five whole turns of lookahead in legacy mode.
        viewportHeight: 400,
      ),
    );
    await tester.pump();
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      controller.jumpTo(controller.position.maxScrollExtent - 400.0 * i);
      await tester.pump();
    }
    // One 400px slice fills the 400px viewport; retention keeps one either
    // side. Anything above four means the overscan ring was added on top.
    expect(
      virtualThreadViewportDebugStats.mountedSlices,
      lessThanOrEqualTo(4),
      reason: 'overscan stacked on the retained window',
    );
  });
}
