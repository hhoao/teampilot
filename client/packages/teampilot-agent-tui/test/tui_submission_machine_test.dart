import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  var current = DateTime(2026, 9, 12, 10);
  TuiSubmission newMachine({TuiSubmissionBudget? budget}) => TuiSubmission(
    budget: budget ?? const TuiSubmissionBudget(stagingMaxAttempts: 3),
    now: () => current,
  );

  group('staging', () {
    test('starts idle and begin enters staging', () {
      final machine = newMachine();
      expect(machine.phase, TuiSubmissionPhase.idle);
      machine.begin();
      expect(machine.phase, TuiSubmissionPhase.staging);
    });

    test('staging miss stays in staging while budget remains', () {
      final machine = newMachine()..begin();
      machine.noteStagingAttempt();
      machine.noteStagingMiss();
      expect(machine.phase, TuiSubmissionPhase.staging);
      expect(machine.canRetryStaging, isTrue);
      expect(machine.stagingAttemptsRemaining, 2);
    });

    test('staging exhausts budget into pasteNotFound', () {
      final machine = newMachine()..begin();
      while (machine.canRetryStaging) {
        machine.noteStagingAttempt();
        machine.noteStagingMiss();
      }
      expect(machine.phase, TuiSubmissionPhase.failed);
      expect(machine.failedReason, TuiSubmissionOutcome.pasteNotFound);
      expect(machine.isTerminal, isTrue);
    });

    test('needle found locks pasted and never returns to staging', () {
      final machine = newMachine()..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      expect(machine.phase, TuiSubmissionPhase.pasted);
      expect(machine.lockedPasted, isTrue);
      machine.noteStagingMiss();
      expect(machine.phase, TuiSubmissionPhase.pasted);
    });

    test('hook ack while staging completes without needing the needle', () {
      final machine = newMachine()..begin();
      machine.noteAckedWhileStaging();
      expect(machine.phase, TuiSubmissionPhase.done);
    });
  });

  group('send', () {
    test('CR issues enter awaitingAck then clears to done', () {
      final machine = newMachine()..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      machine.noteCrIssued();
      expect(machine.phase, TuiSubmissionPhase.awaitingAck);
      expect(machine.lockedPasted, isTrue);
      machine.noteSubmitted();
      expect(machine.phase, TuiSubmissionPhase.done);
    });

    test('send exhaustion fails as crStuck and never re-pastes', () {
      final machine = TuiSubmission(
        budget: const TuiSubmissionBudget(
          stagingMaxAttempts: 3,
          sendMaxCrAttempts: 2,
        ),
        now: () => current,
      )..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      machine.noteCrIssued();
      expect(machine.canRetryCr, isTrue);
      machine.noteCrRetry();
      machine.noteCrRetry();
      expect(machine.canRetryCr, isFalse);
      machine.noteSendExhausted();
      expect(machine.phase, TuiSubmissionPhase.failed);
      expect(machine.failedReason, TuiSubmissionOutcome.crStuck);
    });

    test('awaitingAck expires after sendAckTimeout', () {
      final machine = TuiSubmission(
        budget: const TuiSubmissionBudget(
          stagingMaxAttempts: 3,
          sendAckTimeout: Duration(seconds: 12),
        ),
        now: () => current,
      )..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      current = DateTime(2026, 9, 12, 10);
      machine.noteCrIssued();
      expect(machine.awaitingAckExpired, isFalse);
      current = DateTime(2026, 9, 12, 10, 0, 13);
      expect(machine.awaitingAckExpired, isTrue);
    });

    test('abort mid-send ends aborted', () {
      final machine = newMachine()..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      machine.noteCrIssued();
      machine.abort();
      expect(machine.phase, TuiSubmissionPhase.aborted);
      expect(machine.isTerminal, isTrue);
    });
  });
}
