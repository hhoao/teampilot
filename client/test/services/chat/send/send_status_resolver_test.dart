import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/session/session_phase.dart';
import 'package:teampilot/models/session_live_status.dart';
import 'package:teampilot/services/chat/send/send_status_resolver.dart';
import 'package:teampilot/services/chat/send/send_state.dart';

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
}
