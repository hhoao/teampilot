import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/session/session_phase.dart';
import 'package:teampilot/models/session_live_status.dart';
import 'package:teampilot/services/chat/send/send_status_resolver.dart';
import 'package:teampilot/services/chat/send/send_state.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

import '../../../support/send_fixtures.dart';

void main() {
  test('failed head wins over everything', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [failedTx()]),
      phase: SessionPhase.provisioning,
      provisioningLabel: 'preparing',
      turnInProgress: true,
      sessionHasLeases: true,
      backgroundLabel: null,
    );
    expect(status, isA<NoSessionLiveStatus>());
  });

  test('provisioning label wins over an active transaction', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [activeTx()]),
      phase: SessionPhase.provisioning,
      provisioningLabel: '正在准备远程环境…',
      turnInProgress: false,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<SessionProvisioningStatus>());
  });

  test('an active transaction shows Starting', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [activeTx()]),
      phase: SessionPhase.provisioning,
      provisioningLabel: null,
      turnInProgress: false,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<SessionStartingStatus>());
  });

  test('a working turn shows Running even with an accepted transaction', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [acceptedTx()]),
      phase: SessionPhase.running,
      provisioningLabel: null,
      turnInProgress: true,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<SessionRunningStatus>());
  });

  test('a turn in progress while not running still shows Starting', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [activeTx()]),
      phase: SessionPhase.provisioning,
      provisioningLabel: null,
      turnInProgress: true,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<SessionStartingStatus>());
  });

  test('a creating worktree shows Starting', () {
    final status = resolveSendStatus(
      sends: SendState(
        transactions: [worktreeTx(SendWorktreePhase.creating)],
      ),
      phase: SessionPhase.connecting,
      provisioningLabel: null,
      turnInProgress: false,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<SessionStartingStatus>());
  });

  test('a failed worktree suppresses the footer', () {
    final status = resolveSendStatus(
      sends: SendState(
        transactions: [worktreeTx(SendWorktreePhase.failed)],
      ),
      phase: SessionPhase.connecting,
      provisioningLabel: null,
      turnInProgress: false,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<NoSessionLiveStatus>());
  });

  test('background leases show their label', () {
    final status = resolveSendStatus(
      sends: const SendState(),
      phase: SessionPhase.running,
      provisioningLabel: null,
      turnInProgress: false,
      sessionHasLeases: true,
      backgroundLabel: 'running tests',
    );
    expect(status, isA<SessionBackgroundStatus>());
    expect((status as SessionBackgroundStatus).label, 'running tests');
  });

  test('background leases without a label still show Background', () {
    final status = resolveSendStatus(
      sends: const SendState(),
      phase: SessionPhase.running,
      provisioningLabel: null,
      turnInProgress: false,
      sessionHasLeases: true,
      backgroundLabel: '  ',
    );
    expect(status, isA<SessionBackgroundStatus>());
    expect((status as SessionBackgroundStatus).label, isNull);
  });

  test('a launching session without a transaction shows Starting', () {
    final status = resolveSendStatus(
      sends: const SendState(),
      phase: SessionPhase.connecting,
      provisioningLabel: null,
      turnInProgress: false,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<SessionStartingStatus>());
  });

  test('an idle session shows nothing', () {
    final status = resolveSendStatus(
      sends: const SendState(),
      phase: SessionPhase.idle,
      provisioningLabel: null,
      turnInProgress: false,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<NoSessionLiveStatus>());
  });

  test('a landed head is not visible and shows nothing', () {
    final status = resolveSendStatus(
      sends: SendState(transactions: [landedTx()]),
      phase: SessionPhase.running,
      provisioningLabel: null,
      turnInProgress: false,
      sessionHasLeases: false,
      backgroundLabel: null,
    );
    expect(status, isA<NoSessionLiveStatus>());
  });
}
