import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/session_live_status.dart';
import 'package:teampilot/pages/chat/session_history_live_chrome.dart';
import 'package:teampilot/pages/chat/session_live_status_row.dart';
import 'package:teampilot/widgets/session_working_spinner.dart';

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
    expect(find.text('Running · 00:00'), findsOneWidget);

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

  testWidgets('running uses the session list spinner and a ticking clock', (
    tester,
  ) async {
    var now = DateTime(2026, 1, 1, 12);
    await tester.pumpWidget(
      _host(
        SessionLiveStatusRow(
          status: const SessionRunningStatus(),
          clock: () => now,
        ),
      ),
    );

    expect(find.byType(SessionWorkingSpinner), findsOneWidget);
    expect(find.text('Running · 00:00'), findsOneWidget);

    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Running · 00:03'), findsOneWidget);
  });

  testWidgets('starting uses the session list spinner without a clock', (
    tester,
  ) async {
    await _pumpStatus(tester, const SessionStartingStatus());
    expect(find.byType(SessionWorkingSpinner), findsOneWidget);
    expect(find.text('Starting…'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\d\d:\d\d')), findsNothing);
  });

  testWidgets('background keeps the breathing hourglass', (tester) async {
    await _pumpStatus(tester, const SessionBackgroundStatus(null));
    expect(find.byType(SessionBackgroundWorkMarker), findsOneWidget);
    expect(find.byIcon(Icons.hourglass_bottom_rounded), findsOneWidget);
    expect(find.byType(SessionWorkingSpinner), findsNothing);
  });

  testWidgets('shimmer is dropped when animations are disabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: const SessionLiveStatusRow(status: SessionRunningStatus()),
          ),
        ),
      ),
    );

    expect(find.byType(ShaderMask), findsNothing);
    expect(find.text('Running · 00:00'), findsOneWidget);
  });

  testWidgets('screen readers get the static label, never the digits', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpStatus(tester, const SessionRunningStatus());

    expect(find.bySemanticsLabel('Running'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'\d\d:\d\d')), findsNothing);

    handle.dispose();
  });

  testWidgets('clock stops when the row unmounts', (tester) async {
    var reads = 0;
    await tester.pumpWidget(
      _host(
        SessionLiveStatusRow(
          status: const SessionRunningStatus(),
          clock: () {
            reads++;
            return DateTime(2026, 1, 1, 12);
          },
        ),
      ),
    );
    final readsAtMount = reads;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(reads, readsAtMount);
  });

  testWidgets('no live status renders nothing', (tester) async {
    await _pumpStatus(tester, const NoSessionLiveStatus());
    expect(find.byKey(kSessionHistoryRunningFooterKey), findsNothing);
  });

  testWidgets('background to running restarts the clock', (tester) async {
    var now = DateTime(2026, 1, 1, 12);
    Widget row(SessionLiveStatus status) => _host(
      SessionLiveStatusRow(status: status, clock: () => now),
    );

    await tester.pumpWidget(row(const SessionBackgroundStatus(null)));
    now = now.add(const Duration(seconds: 5));
    await tester.pumpWidget(row(const SessionRunningStatus()));

    expect(find.text('Running · 00:00'), findsOneWidget);
  });

  testWidgets('starting to running keeps the clock', (tester) async {
    var now = DateTime(2026, 1, 1, 12);
    Widget row(SessionLiveStatus status) => _host(
      SessionLiveStatusRow(status: status, clock: () => now),
    );

    await tester.pumpWidget(row(const SessionStartingStatus()));
    now = now.add(const Duration(seconds: 4));
    await tester.pumpWidget(row(const SessionRunningStatus()));

    expect(find.text('Running · 00:04'), findsOneWidget);
  });

  testWidgets('running to starting stops the timer but keeps the clock', (
    tester,
  ) async {
    var now = DateTime(2026, 1, 1, 12);
    Widget row(SessionLiveStatus status) => _host(
      SessionLiveStatusRow(status: status, clock: () => now),
    );

    await tester.pumpWidget(row(const SessionRunningStatus()));
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Running · 00:03'), findsOneWidget);

    await tester.pumpWidget(row(const SessionStartingStatus()));
    expect(find.text('Starting…'), findsOneWidget);

    now = now.add(const Duration(seconds: 5));
    await tester.pumpWidget(row(const SessionRunningStatus()));
    expect(find.text('Running · 00:08'), findsOneWidget);
  });

  testWidgets('explicit startedAt wins and survives a remount', (
    tester,
  ) async {
    final startedAt = DateTime(2026, 1, 1, 12);
    var now = startedAt.add(const Duration(seconds: 30));
    Widget row() => _host(
      SessionLiveStatusRow(
        status: const SessionRunningStatus(),
        clock: () => now,
        startedAt: startedAt,
      ),
    );

    await tester.pumpWidget(row());
    expect(find.text('Running · 00:30'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    now = startedAt.add(const Duration(seconds: 31));
    await tester.pumpWidget(row());
    expect(find.text('Running · 00:31'), findsOneWidget);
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
