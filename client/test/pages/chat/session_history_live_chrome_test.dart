import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/member_remote_provision_progress.dart';
import 'package:teampilot/models/session_live_status.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  final now = DateTime(2026, 1, 1, 12);
  final previous = DateTime(2026, 1, 1, 11);

  test('inactive statuses clear the turn start', () {
    expect(
      advanceLiveTurnStart(
        status: const NoSessionLiveStatus(),
        previous: previous,
        now: now,
      ),
      isNull,
    );
    expect(
      advanceLiveTurnStart(
        status: const SessionBackgroundStatus(null),
        previous: previous,
        now: now,
      ),
      isNull,
    );
  });

  test('an active status without a start anchors to now', () {
    for (final status in <SessionLiveStatus>[
      const SessionStartingStatus(),
      const SessionRunningStatus(),
      const SessionProvisioningStatus('preparing'),
    ]) {
      expect(
        advanceLiveTurnStart(status: status, previous: null, now: now),
        now,
      );
    }
  });

  test('an active status keeps an existing start', () {
    for (final status in <SessionLiveStatus>[
      const SessionStartingStatus(),
      const SessionRunningStatus(),
      const SessionProvisioningStatus('preparing'),
    ]) {
      expect(
        advanceLiveTurnStart(status: status, previous: previous, now: now),
        previous,
      );
    }
  });

  test('background then running starts a new turn', () {
    final cleared = advanceLiveTurnStart(
      status: const SessionBackgroundStatus(null),
      previous: previous,
      now: now,
    );
    expect(cleared, isNull);
    expect(
      advanceLiveTurnStart(
        status: const SessionRunningStatus(),
        previous: cleared,
        now: now,
      ),
      now,
    );
  });

  group('historyTurnInFlight', () {
    test('stop suppresses residual sessionBusy so Running chrome clears', () {
      // Compose Stop clears awaiting; PTY may still look busy for idleAfter.
      expect(
        historyTurnInFlight(
          isSubmitting: false,
          awaitingAssistant: false,
          sessionBusy: true,
          userStoppedTurn: true,
        ),
        isFalse,
      );
    });

    test('sessionBusy alone keeps turn in flight until Stop', () {
      expect(
        historyTurnInFlight(
          isSubmitting: false,
          awaitingAssistant: false,
          sessionBusy: true,
          userStoppedTurn: false,
        ),
        isTrue,
      );
    });

    test('awaitingAssistant keeps turn in flight even after Stop latch', () {
      // Stop handler must clear awaiting; if it is still true, chrome stays.
      expect(
        historyTurnInFlight(
          isSubmitting: false,
          awaitingAssistant: true,
          sessionBusy: false,
          userStoppedTurn: true,
        ),
        isTrue,
      );
    });
  });

  group('SessionHistoryLiveChromeX.resolve', () {
    test('none when turn not in flight', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: false,
          memberRunning: false,
          sessionConnecting: true,
        ),
        SessionHistoryLiveChrome.none,
      );
    });

    test('starting while connecting before PTY up', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: true,
          memberRunning: false,
          sessionConnecting: true,
        ),
        SessionHistoryLiveChrome.starting,
      );
    });

    test('starting when awaiting but member not running yet', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: true,
          memberRunning: false,
          sessionConnecting: false,
        ),
        SessionHistoryLiveChrome.starting,
      );
    });

    test('starting when delivering and member not running yet', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: true,
          memberRunning: false,
          sessionConnecting: false,
          isDelivering: true,
        ),
        SessionHistoryLiveChrome.starting,
      );
    });

    test('starting when delivering even if member PTY is up', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: true,
          memberRunning: true,
          sessionConnecting: false,
          isDelivering: true,
        ),
        SessionHistoryLiveChrome.starting,
      );
    });

    test('running once member PTY is up', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: true,
          memberRunning: true,
          sessionConnecting: false,
        ),
        SessionHistoryLiveChrome.running,
      );
    });

    test('running when inTurn even if member not running yet', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: true,
          memberRunning: false,
          sessionConnecting: false,
          isInTurn: true,
        ),
        SessionHistoryLiveChrome.running,
      );
    });

    test('running when attention even if delivering', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: true,
          memberRunning: false,
          sessionConnecting: false,
          isDelivering: true,
          isAttention: true,
        ),
        SessionHistoryLiveChrome.running,
      );
    });

    test('running while inTurn even if connecting flag stale', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: true,
          memberRunning: false,
          sessionConnecting: true,
          isInTurn: true,
        ),
        SessionHistoryLiveChrome.running,
      );
    });

    test('background when no turn in flight but the seat holds leases', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: false,
          memberRunning: true,
          sessionConnecting: false,
          sessionHasLeases: true,
        ),
        SessionHistoryLiveChrome.background,
      );
    });

    test('none when no turn in flight and no leases', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: false,
          memberRunning: true,
          sessionConnecting: false,
        ),
        SessionHistoryLiveChrome.none,
      );
    });

    test('an in-flight turn wins over background leases', () {
      expect(
        SessionHistoryLiveChromeX.resolve(
          turnInFlight: true,
          memberRunning: true,
          sessionConnecting: false,
          sessionHasLeases: true,
        ),
        SessionHistoryLiveChrome.running,
      );
    });
  });

  group('remoteProvisionFooterLabel', () {
    const preparing = 'Preparing remote environment…';

    MemberRemoteProvisionProgress progress({String? error}) =>
        MemberRemoteProvisionProgress(
          memberId: 'm1',
          phase: CliInstallPhase.syncingRemoteWorkspace,
          hostLabel: 'dev-box',
          error: error,
        );

    test('null when no provision is in flight', () {
      expect(remoteProvisionFooterLabel(null, preparing), isNull);
    });

    test('returns the fixed label while provisioning', () {
      expect(remoteProvisionFooterLabel(progress(), preparing), preparing);
    });

    test('null when provision failed', () {
      expect(
        remoteProvisionFooterLabel(progress(error: 'boom'), preparing),
        isNull,
      );
    });
  });
}
