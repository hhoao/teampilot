import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/session_live_status.dart';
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
    expect(find.text('Background work running… · npm install'), findsOneWidget);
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
      bool pendingEdit = false,
    }) => resolveSessionLiveStatus(
      liveChrome: liveChrome,
      provisioningLabel: provisioningLabel,
      backgroundLabel: backgroundLabel,
      pendingEdit: pendingEdit,
    );

    test('provisioning outranks every other source', () {
      final status = resolve(
        liveChrome: SessionHistoryLiveChrome.running,
        provisioningLabel: 'Provisioning remote env',
      );
      expect(status, isA<SessionProvisioningStatus>());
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
        isA<SessionBackgroundStatus>().having(
          (s) => s.label,
          'label',
          'npm install',
        ),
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

  group('formatElapsedLabel', () {
    test('formats mm:ss below an hour', () {
      expect(formatElapsedLabel(Duration.zero), '00:00');
      expect(formatElapsedLabel(const Duration(seconds: 9)), '00:09');
      expect(formatElapsedLabel(const Duration(seconds: 59)), '00:59');
      expect(formatElapsedLabel(const Duration(seconds: 60)), '01:00');
      expect(formatElapsedLabel(const Duration(seconds: 3599)), '59:59');
    });

    test('formats h:mm:ss at and above an hour', () {
      expect(formatElapsedLabel(const Duration(seconds: 3600)), '1:00:00');
      expect(formatElapsedLabel(const Duration(seconds: 3661)), '1:01:01');
    });

    test('clamps negative durations to zero', () {
      expect(formatElapsedLabel(const Duration(seconds: -5)), '00:00');
    });
  });
}
