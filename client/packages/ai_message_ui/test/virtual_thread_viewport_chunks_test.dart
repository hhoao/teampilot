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
  bool? stickToEnd,
  int? chunkTargetNodes,
  void Function(TurnVisibleRange)? onVisibleRange,
  String? revealMessageId,
  int revealEpoch = 0,
  void Function(double)? onRevealOffset,
}) {
  return MaterialApp(
    // [Align] keeps the route's tight screen constraints from overriding the
    // 400px viewport (a root SizedBox would be stretched to the test surface).
    home: Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        height: 400,
        child: SingleChildScrollView(
          controller: controller,
          child: ValueListenableBuilder<bool>(
            valueListenable: allowFill,
            builder: (_, allow, __) => VirtualThreadViewport(
              messages: messages,
              scrollController: controller,
              anchorEnd: anchorEnd,
              overscan: 5,
              estimateHeight: 100,
              mountTurns: mountTurns,
              fillDataWindow: true,
              allowFill: allow,
              chunkTargetNodes: chunkTargetNodes ?? kChunkTargetNodes,
              // Same open regime as the host: keep the offset at the anchored
              // end until the first user scroll releases the stick.
              suppressMeasureScrollCorrection: stickToEnd ?? anchorEnd,
              revealMessageId: revealMessageId,
              revealEpoch: revealEpoch,
              onRevealOffset: onRevealOffset,
              onVisibleRange: onVisibleRange,
              messageBuilder: (_, m) =>
                  SizedBox(height: 100, child: Text('whole-${m.id}')),
              chunkMessageBuilder: (_, m, range) {
                final key = '${m.id}#${range.start}';
                log.built.add(key);
                return SizedBox(
                  height: 400,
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

  testWidgets('allowFill stays closed, then fills one chunk per frame', (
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
        anchorEnd: true,
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final closed = log.built.length;
    expect(closed, lessThanOrEqualTo(4));

    allowFill.value = true;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(log.built.length, greaterThan(closed));
    expect(log.built.any((k) => k == 'a0#0'), isTrue);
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
}
