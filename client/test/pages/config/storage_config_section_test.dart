import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teampilot/cubits/storage_maintenance_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/pages/config/storage_config_section.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';
import 'package:teampilot/utils/ui/app_keys.dart';

StorageUsage _usage({
  bool measurable = true,
  int bytes = 2048,
  int cacheHits = 0,
}) => StorageUsage(
  sessions: [
    SessionUsage(
      ref: const SessionRef(
        workspaceId: 'w1',
        sessionId: 's1',
        title: 'S1',
        updatedAt: 0,
        pinned: false,
        running: false,
        dir: '/root/w1/s1',
      ),
      bytes: bytes,
      logBytes: 1024,
      cacheBytes: 512,
    ),
  ],
  totalBytes: bytes,
  runtimeLogBytes: 1024,
  cliCacheBytes: 512,
  measurable: measurable,
  scannedAt: DateTime.utc(2026, 12, 11),
  cacheHits: cacheHits,
);

Widget _host(
  StorageMaintenanceState state, {
  void Function(StorageCategory, bool)? onToggle,
  VoidCallback? onClean,
  VoidCallback? onRecalculate,
}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: StorageMaintenanceView(
        state: state,
        showHeading: true,
        onToggleCategory: onToggle ?? (_, __) {},
        onCutoff: (_) {},
        onRefresh: () {},
        onRecalculate: onRecalculate ?? () {},
        onClean: onClean ?? () {},
        onAutoChanged: (_) {},
        onToggleExpanded: () {},
      ),
    ),
  );
}

void main() {
  testWidgets('shows the total and per-category sizes', (tester) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(phase: StoragePhase.ready, usage: _usage()),
      ),
    );

    expect(find.textContaining('2.0 KB'), findsWidgets);
    expect(find.byKey(AppKeys.storageCleanupButton), findsOneWidget);
  });

  testWidgets('disables the clean button with an empty selection', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(
          phase: StoragePhase.ready,
          usage: _usage(),
          selected: const {},
        ),
      ),
    );

    final button = tester.widget<FilledButton>(
      find.byKey(AppKeys.storageCleanupButton),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('disables the cutoff chips while old sessions are unchecked', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(
          phase: StoragePhase.ready,
          usage: _usage(),
          selected: const {StorageCategory.runtimeLogs},
        ),
      ),
    );

    final chip = tester.widget<ChoiceChip>(find.byType(ChoiceChip).first);
    expect(chip.onSelected, isNull);
  });

  testWidgets('shows a dash instead of bytes on remote planes', (tester) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(
          phase: StoragePhase.ready,
          usage: _usage(measurable: false),
        ),
      ),
    );

    expect(find.text('—'), findsWidgets);
  });

  testWidgets('clean button invokes the callback', (tester) async {
    var cleaned = false;
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(phase: StoragePhase.ready, usage: _usage()),
        onClean: () => cleaned = true,
      ),
    );

    await tester.tap(find.byKey(AppKeys.storageCleanupButton));
    await tester.pump();

    expect(cleaned, isTrue);
  });

  testWidgets('shows the cache reuse count when sessions were served', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(
          phase: StoragePhase.ready,
          usage: _usage(cacheHits: 3),
        ),
      ),
    );

    expect(find.textContaining('3 sessions'), findsOneWidget);
    expect(find.byKey(AppKeys.storageRecalculateButton), findsOneWidget);
  });

  testWidgets('recalculate action invokes the callback', (tester) async {
    var recalculated = false;
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(phase: StoragePhase.ready, usage: _usage()),
        onRecalculate: () => recalculated = true,
      ),
    );

    await tester.tap(find.byKey(AppKeys.storageRecalculateButton));
    await tester.pump();

    expect(recalculated, isTrue);
  });
}
