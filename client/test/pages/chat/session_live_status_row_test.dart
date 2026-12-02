import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/session_live_status.dart';
import 'package:teampilot/models/worktree_launch_status.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot/pages/chat/session_live_status_row.dart';

Widget _host(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: appLocalizationsSupportedLocales,
  locale: locale,
  home: Scaffold(body: child),
);

Future<void> _pumpStatus(
  WidgetTester tester,
  SessionLiveStatus status, {
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    _host(SessionLiveStatusRow(status: status), locale: locale),
  );
  await tester.pump();
}

void main() {
  testWidgets('renders one row per status', (tester) async {
    await _pumpStatus(tester, const SessionRunningStatus());
    expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
    expect(find.text('Running…'), findsOneWidget);

    await _pumpStatus(tester, const SessionStartingStatus());
    expect(find.text('Starting…'), findsOneWidget);

    await _pumpStatus(
      tester,
      const SessionProvisioningStatus('Provisioning remote env'),
    );
    expect(find.text('Provisioning remote env'), findsOneWidget);

    await _pumpStatus(tester, const SessionBackgroundStatus(null));
    expect(find.text('Background work running…'), findsOneWidget);

    await _pumpStatus(tester, const SessionBackgroundStatus('npm install'));
    expect(
      find.text('Background work running… · npm install'),
      findsOneWidget,
    );
  });

  testWidgets('starting task uses the worktree copy and no chevron', (
    tester,
  ) async {
    await _pumpStatus(
      tester,
      const SessionStartingTaskStatus(),
      locale: const Locale('zh'),
    );
    expect(find.text('正在启动任务'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });

  testWidgets('no live status renders nothing', (tester) async {
    await _pumpStatus(tester, const NoSessionLiveStatus());
    expect(find.byKey(kSessionHistoryRunningFooterKey), findsNothing);
  });

  group('resolveSessionLiveStatus precedence', () {
    SessionLiveStatus resolve({
      SessionHistoryLiveChrome liveChrome = SessionHistoryLiveChrome.none,
      String? provisioningLabel,
      String? backgroundLabel,
      WorktreeLaunchStatus? worktreeLaunch,
      bool worktreeTaskLaunching = false,
      bool pendingEdit = false,
    }) => resolveSessionLiveStatus(
      liveChrome: liveChrome,
      provisioningLabel: provisioningLabel,
      backgroundLabel: backgroundLabel,
      worktreeLaunch: worktreeLaunch,
      worktreeTaskLaunching: worktreeTaskLaunching,
      pendingEdit: pendingEdit,
    );

    test('provisioning outranks every other source', () {
      final status = resolve(
        liveChrome: SessionHistoryLiveChrome.running,
        provisioningLabel: 'Provisioning remote env',
        worktreeLaunch: const WorktreeLaunchStatus(
          phase: WorktreeLaunchPhase.created,
        ),
        worktreeTaskLaunching: true,
      );
      expect(status, isA<SessionProvisioningStatus>());
    });

    test('starting task outranks generic running', () {
      final status = resolve(
        liveChrome: SessionHistoryLiveChrome.running,
        worktreeLaunch: const WorktreeLaunchStatus(
          phase: WorktreeLaunchPhase.created,
        ),
        worktreeTaskLaunching: true,
      );
      expect(status, isA<SessionStartingTaskStatus>());
    });

    test('starting task only applies once the worktree is created', () {
      final status = resolve(
        liveChrome: SessionHistoryLiveChrome.running,
        worktreeLaunch: const WorktreeLaunchStatus(
          phase: WorktreeLaunchPhase.creating,
        ),
        worktreeTaskLaunching: true,
      );
      expect(status, isA<SessionRunningStatus>());
    });

    test('pending edit shows running even with no live chrome', () {
      expect(resolve(pendingEdit: true), isA<SessionRunningStatus>());
    });

    test('maps background, starting, running, and none', () {
      expect(
        resolve(
          liveChrome: SessionHistoryLiveChrome.background,
          backgroundLabel: 'npm install',
        ),
        isA<SessionBackgroundStatus>()
            .having((s) => s.label, 'label', 'npm install'),
      );
      expect(
        resolve(liveChrome: SessionHistoryLiveChrome.starting),
        isA<SessionStartingStatus>(),
      );
      expect(
        resolve(liveChrome: SessionHistoryLiveChrome.running),
        isA<SessionRunningStatus>(),
      );
      expect(resolve(), isA<NoSessionLiveStatus>());
    });
  });
}
