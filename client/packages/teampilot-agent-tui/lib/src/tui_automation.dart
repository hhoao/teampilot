import 'tui_automation_needle.dart';
import 'tui_bracketed_paste_writer.dart';
import 'tui_cr_ack.dart';
import 'tui_delivery_outcome.dart';
import 'tui_paste_probe.dart';
import 'tui_protocol_config.dart';
import 'tui_screen_probe.dart';
import 'tui_submission_machine.dart';
import 'tui_surface.dart';

final class TuiAutomation {
  TuiAutomation({
    required TuiSurface surface,
    required TuiBracketedPasteWriter writer,
    required TuiProtocolConfig config,
    bool Function()? isAcked,
    bool Function()? isAborted,
  }) : _surface = surface,
       _writer = writer,
       _config = config,
       _isAcked = isAcked ?? (() => false),
       _isAborted = isAborted ?? (() => false) {
    _pasteProbe = TuiPasteProbe(
      surface: surface,
      config: config,
      isAborted: _isAborted,
    );
  }

  final TuiSurface _surface;
  final TuiBracketedPasteWriter _writer;
  final TuiProtocolConfig _config;
  final bool Function() _isAcked;
  final bool Function() _isAborted;
  late final TuiPasteProbe _pasteProbe;

  TuiSubmissionBudget get submissionBudget => TuiSubmissionBudget(
    stagingMaxAttempts: _config.timing.stagingMaxAttempts,
    stagingRetryInterval: _config.timing.stagingRetryInterval,
    sendMaxCrAttempts: _config.timing.crMaxAttempts,
    sendAckTimeout: _config.timing.sendAckTimeout,
  );

  bool isTextVisible(String text) =>
      _pasteProbe.locatePasteAck(TuiAutomationNeedle.forText(text)) != null;

  Future<TuiDeliveryOutcome> deliverPasteAndSubmit(String text) {
    final machine = TuiSubmission(budget: submissionBudget)..begin();
    return continueSubmission(machine, text);
  }

  Future<TuiDeliveryOutcome> continueSubmission(
    TuiSubmission machine,
    String text,
  ) async {
    if (_isAcked()) {
      machine.noteAckedWhileStaging();
      return _machineOutcome(machine);
    }
    if (_isAborted()) {
      machine.abort();
      return _machineOutcome(machine);
    }
    return _driveToTerminal(machine, text);
  }

  Future<TuiDeliveryOutcome> _driveToTerminal(
    TuiSubmission machine,
    String text,
  ) async {
    var anchor = machine.stagedAnchor ?? _stagedAnchor(text);
    while (!machine.isTerminal) {
      switch (machine.phase) {
        case TuiSubmissionPhase.staging:
          anchor = await _stagingOnce(machine, text);
          if (machine.phase == TuiSubmissionPhase.staging) {
            if (_isAcked()) {
              machine.noteAckedWhileStaging();
              return _machineOutcome(machine);
            }
            if (_isAborted()) {
              machine.abort();
              return _machineOutcome(machine);
            }
            if (machine.canRetryStaging) {
              if (_config.timing.stagingRetryInterval > Duration.zero) {
                await Future<void>.delayed(_config.timing.stagingRetryInterval);
              }
              continue;
            }
            machine.noteStagingMiss();
            return _machineOutcome(machine);
          }
          continue;
        case TuiSubmissionPhase.pasted:
        case TuiSubmissionPhase.awaitingAck:
          if (anchor == null) {
            machine.abort();
            continue;
          }
          await _sendOnce(machine, anchor, text);
          continue;
        case TuiSubmissionPhase.idle:
        case TuiSubmissionPhase.done:
        case TuiSubmissionPhase.failed:
        case TuiSubmissionPhase.aborted:
          return _machineOutcome(machine);
      }
    }
    return _machineOutcome(machine);
  }

  Future<TuiPromptAnchor?> _stagingOnce(
    TuiSubmission machine,
    String text,
  ) async {
    machine.noteStagingAttempt();
    bool canExecute() => !_isAcked() && !_isAborted();
    await _surface.sync();
    await _writer.clearStagedInput(canExecute: canExecute);
    await Future<void>.delayed(_config.timing.afterClear);
    final needle = TuiAutomationNeedle.forText(text);
    final preBaseline = await _pasteProbe.captureBaseline(needle);
    await _writer.pasteText(text, canExecute: canExecute);
    final anchor = await _pasteProbe.pollForNeedle(
      needle,
      minSettle:
          _config.pasteSettle +
          _config.timing.afterPaste +
          _pasteProbe.extraSettleForLength(text),
      pollTimeout: _pasteProbe.pastePollBudget(text),
    );
    if (anchor == null) return null;
    if (preBaseline != null && anchor.row <= preBaseline.row) return null;
    machine.noteNeedleFound(anchor);
    return anchor;
  }

  Future<void> _sendOnce(
    TuiSubmission machine,
    TuiPromptAnchor anchor,
    String text,
  ) async {
    if (machine.phase == TuiSubmissionPhase.pasted) {
      await _settleAfterPasteAck();
      if (_config.dismissMentionPopup && text.contains('@')) {
        await _writer.dismissComposerPopup(
          canExecute: () => !_isAcked() && !_isAborted(),
        );
        final delay = _config.timing.afterDismissPopup > Duration.zero
            ? _config.timing.afterDismissPopup
            : const Duration(milliseconds: 150);
        await Future<void>.delayed(delay);
      }
      machine.noteCrIssued();
    }
    if (machine.phase != TuiSubmissionPhase.awaitingAck) return;
    if (_isAcked()) {
      machine.noteSubmitted();
      return;
    }
    if (_isAborted()) {
      machine.abort();
      return;
    }
    if (!_config.crAckConfig.hookSubmitAck &&
        _config.crAckConfig.strategy != TuiCrAckStrategy.timed &&
        isTuiPromptSubmitted(
          _surface.grid,
          anchor,
          strategy: _config.crAckConfig.strategy,
          scanRows: _pasteProbe.probeScanRows,
        )) {
      machine.noteSubmitted();
      return;
    }
    final outcome = await TuiCrAckRunner(
      surface: _surface,
      writer: _writer,
      config: _config,
      machine: machine,
      isAcked: _isAcked,
      isAborted: _isAborted,
    ).run(anchor);
    switch (outcome) {
      case TuiDeliveryOutcome.submitted:
        machine.noteSubmitted();
      case TuiDeliveryOutcome.crStuck:
        machine.noteSendExhausted();
      case TuiDeliveryOutcome.aborted:
        machine.abort();
      case TuiDeliveryOutcome.pasteNotFound:
        machine.abort();
    }
  }

  TuiPromptAnchor? _stagedAnchor(String text) =>
      _pasteProbe.locatePasteAck(TuiAutomationNeedle.forText(text));

  Future<void> _settleAfterPasteAck() async {
    if (_config.crAckConfig.strategy != TuiCrAckStrategy.composerMovesDown) {
      return;
    }
    final extra = _config.timing.afterPasteAck > _config.pasteSettle
        ? _config.timing.afterPasteAck
        : _config.pasteSettle;
    if (extra > Duration.zero) await Future<void>.delayed(extra);
  }

  TuiDeliveryOutcome _machineOutcome(TuiSubmission machine) =>
      switch (machine.phase) {
        TuiSubmissionPhase.done => TuiDeliveryOutcome.submitted,
        TuiSubmissionPhase.failed =>
          machine.failedReason == TuiSubmissionOutcome.crStuck
              ? TuiDeliveryOutcome.crStuck
              : TuiDeliveryOutcome.pasteNotFound,
        TuiSubmissionPhase.aborted => TuiDeliveryOutcome.aborted,
        _ => throw StateError(
          'submission machine ended non-terminal: ${machine.phase}',
        ),
      };
}
