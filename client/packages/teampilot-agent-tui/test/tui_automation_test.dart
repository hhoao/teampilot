import 'dart:convert';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/scripted_tui_surface.dart';

void main() {
  test('timed delivery writes one bracketed paste and one CR', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.instantTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.timed),
      ),
    );

    expect(
      await h.automation.deliverPasteAndSubmit('hello'),
      TuiDeliveryOutcome.submitted,
    );
    expect(h.pasteCount, 1);
    expect(h.crCount, 1);
  });

  test('staging retries clear and paste until the needle appears', () async {
    final h = _Harness(rows: ['> ']);
    var pasteWrites = 0;
    h.onWrite = (bytes) {
      if (_text(bytes).startsWith('\x1b[200~')) {
        pasteWrites++;
        if (pasteWrites == 2) h.surface.show(['> hello']);
      }
    };

    expect(
      await h.automation.deliverPasteAndSubmit('hello'),
      TuiDeliveryOutcome.submitted,
    );
    expect(h.pasteCount, 2);
    expect(h.clearCount, 6);
  });

  test('staging budget exhaustion returns pasteNotFound', () async {
    final h = _Harness(rows: ['> ']);

    expect(
      await h.automation.deliverPasteAndSubmit('never lands'),
      TuiDeliveryOutcome.pasteNotFound,
    );
    expect(h.pasteCount, 2);
    expect(h.crCount, 0);
  });

  test('collapsed paste chrome ACKs a hidden long body', () async {
    final h = _Harness(rows: ['❯ [Pasted text #3 +17 lines]']);

    expect(
      await h.automation.deliverPasteAndSubmit('long\n${'x' * 5000}\nbody'),
      TuiDeliveryOutcome.submitted,
    );
    expect(h.crCount, 1);
  });

  test('pasted latch sends CR only and never re-pastes', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.instantTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.timed),
      ),
    );
    final machine = TuiSubmission(budget: h.automation.submissionBudget)
      ..begin();
    machine.noteNeedleFound();

    expect(
      await h.automation.continueSubmission(machine, 'hello'),
      TuiDeliveryOutcome.submitted,
    );
    expect(h.pasteCount, 0);
    expect(h.clearCount, 0);
    expect(h.crCount, 1);
  });

  test('hook-only mode ignores a grid that says submitted', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.instantTiming,
        crAckConfig: TuiCrAckConfig(
          strategy: TuiCrAckStrategy.composerMovesDown,
          hookSubmitAck: true,
        ),
      ),
    );

    expect(
      await h.automation.deliverPasteAndSubmit('hello'),
      TuiDeliveryOutcome.crStuck,
    );
    expect(h.crCount, 1);
  });

  test('timed strategy never overrides authoritative hook ACK', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.instantTiming,
        crAckConfig: TuiCrAckConfig(
          strategy: TuiCrAckStrategy.timed,
          hookSubmitAck: true,
        ),
      ),
    );

    expect(
      await h.automation.deliverPasteAndSubmit('hello'),
      TuiDeliveryOutcome.crStuck,
    );
    expect(h.crCount, 1);
  });

  test(
    'hook confirmation after the first CR prevents every later CR',
    () async {
      var acked = false;
      final h = _Harness(
        rows: ['> hello'],
        config: const TuiProtocolConfig(
          timing: TuiAutomationTiming.controlledTiming,
          crAckConfig: TuiCrAckConfig(hookSubmitAck: true),
        ),
      );
      h.surface.onPaintWait = () async {
        if (h.crCount > 0) acked = true;
      };
      final automation = TuiAutomation(
        surface: h.surface,
        writer: h.writer,
        config: h.config,
        isAcked: () => acked,
      );

      expect(
        await automation.deliverPasteAndSubmit('hello'),
        TuiDeliveryOutcome.submitted,
      );
      expect(h.crCount, 1);
    },
  );

  test(
    'paste baseline accepts only a fresh row below stale transcript echo',
    () async {
      final h = _Harness(
        rows: ['old hello', '> '],
        config: const TuiProtocolConfig(
          timing: TuiAutomationTiming.controlledTiming,
          crAckConfig: TuiCrAckConfig(
            strategy: TuiCrAckStrategy.timed,
            pasteBaseline: true,
          ),
        ),
      );
      h.onWrite = (bytes) {
        final text = _text(bytes);
        if (text == '\x15') h.surface.show(['old hello', '> ']);
        if (text.startsWith('\x1b[200~')) {
          h.surface.show(['old hello', '> hello']);
        }
      };

      expect(
        await h.automation.deliverPasteAndSubmit('hello'),
        TuiDeliveryOutcome.submitted,
      );
      expect(h.crCount, 1);
    },
  );

  test(
    'paste baseline rejects a stale echo when the fresh paste never lands',
    () async {
      final h = _Harness(
        rows: ['old hello', '> '],
        config: const TuiProtocolConfig(
          timing: TuiAutomationTiming.controlledTiming,
          crAckConfig: TuiCrAckConfig(pasteBaseline: true),
        ),
      );
      h.onWrite = (bytes) {
        if (_text(bytes) == '\x15') {
          h.surface.show(['old hello', '> ']);
        }
      };

      expect(
        await h.automation.deliverPasteAndSubmit('hello'),
        TuiDeliveryOutcome.pasteNotFound,
      );
      expect(h.crCount, 0);
    },
  );

  test('mention popup dismissal writes ESC and waits before CR', () async {
    final h = _Harness(
      rows: ['> @file'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.timed),
        dismissMentionPopup: true,
      ),
    );
    final stopwatch = Stopwatch()..start();

    expect(
      await h.automation.deliverPasteAndSubmit('@file'),
      TuiDeliveryOutcome.submitted,
    );
    stopwatch.stop();

    final texts = h.channel.written.map(_text).toList();
    expect(texts.indexOf('\x1b'), lessThan(texts.indexOf('\r')));
    expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(80));
  });

  test('anchored CR retries while the needle remains staged', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(
          strategy: TuiCrAckStrategy.composerMovesDown,
        ),
      ),
    );
    h.surface.onPaintWait = () async {
      if (h.crCount >= 3) h.surface.show(['> '], cursorRow: 0);
    };

    expect(
      await h.automation.deliverPasteAndSubmit('hello'),
      TuiDeliveryOutcome.submitted,
    );
    expect(h.crCount, 3);
    expect(h.pasteCount, 1);
  });

  test(
    'composerMovesDown waits pasteSettle after the needle before CR',
    () async {
      final h = _Harness(
        rows: ['> hello'],
        config: const TuiProtocolConfig(
          timing: TuiAutomationTiming.controlledTiming,
          crAckConfig: TuiCrAckConfig(
            strategy: TuiCrAckStrategy.composerMovesDown,
          ),
          pasteSettle: Duration(milliseconds: 20),
        ),
      );
      h.surface.onPaintWait = () async {
        if (h.crCount > 0) h.surface.show(['> '], cursorRow: 0);
      };
      final stopwatch = Stopwatch()..start();

      expect(
        await h.automation.deliverPasteAndSubmit('hello'),
        TuiDeliveryOutcome.submitted,
      );
      stopwatch.stop();

      expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(20));
    },
  );

  test('the active machine CR budget bounds anchored retries', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(
          strategy: TuiCrAckStrategy.composerMovesDown,
        ),
      ),
    );
    final machine = TuiSubmission(
      budget: const TuiSubmissionBudget(
        stagingMaxAttempts: 2,
        sendMaxCrAttempts: 0,
        sendAckTimeout: Duration(milliseconds: 500),
      ),
    )..begin();
    machine.noteNeedleFound(
      const TuiPromptAnchor(row: 0, startCol: 2, needle: 'hello'),
    );

    expect(
      await h.automation.continueSubmission(machine, 'hello'),
      TuiDeliveryOutcome.crStuck,
    );
    expect(h.crCount, 1);
  });

  test(
    'awaitingAck resumes with the retained anchor after the needle leaves',
    () async {
      final h = _Harness(
        rows: ['> '],
        cursorRow: 0,
        config: const TuiProtocolConfig(
          timing: TuiAutomationTiming.controlledTiming,
          crAckConfig: TuiCrAckConfig(
            strategy: TuiCrAckStrategy.composerMovesDown,
          ),
        ),
      );
      final machine = TuiSubmission(budget: h.automation.submissionBudget)
        ..begin();
      machine.noteNeedleFound(
        const TuiPromptAnchor(row: 0, startCol: 2, needle: 'hello'),
      );
      machine.noteCrIssued();

      expect(
        await h.automation.continueSubmission(machine, 'hello'),
        TuiDeliveryOutcome.submitted,
      );
      expect(h.crCount, 0);
    },
  );

  test(
    'awaitingAck without a retained or discoverable anchor aborts safely',
    () async {
      final h = _Harness(rows: ['> '], cursorRow: 0);
      final machine = TuiSubmission(budget: h.automation.submissionBudget)
        ..begin();
      machine.noteNeedleFound();
      machine.noteCrIssued();

      expect(
        await h.automation.continueSubmission(machine, 'hello'),
        TuiDeliveryOutcome.aborted,
      );
      expect(h.crCount, 0);
    },
  );
}

final class _Harness {
  _Harness({
    required List<String> rows,
    int cursorRow = 0,
    TuiProtocolConfig config = const TuiProtocolConfig(
      timing: TuiAutomationTiming.controlledTiming,
      crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.timed),
    ),
  }) : config = config,
       surface = ScriptedTuiSurface.fromRows(rows, cursorRow: cursorRow) {
    writer = TuiBracketedPasteWriter(
      channel,
      onWrite: (bytes) => onWrite?.call(bytes),
    );
    automation = TuiAutomation(
      surface: surface,
      writer: writer,
      config: config,
    );
  }

  final InMemoryByteChannel channel = InMemoryByteChannel();
  final ScriptedTuiSurface surface;
  final TuiProtocolConfig config;
  late final TuiBracketedPasteWriter writer;
  late final TuiAutomation automation;
  void Function(Uint8List bytes)? onWrite;

  int get pasteCount => channel.written
      .where((bytes) => _text(bytes).startsWith('\x1b[200~'))
      .length;
  int get clearCount =>
      channel.written.where((bytes) => _text(bytes) == '\x15').length;
  int get crCount =>
      channel.written.where((bytes) => _text(bytes) == '\r').length;
}

String _text(Uint8List bytes) => utf8.decode(bytes);
