import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/storage_maintenance_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/pages/config/storage_config_section.dart';
import 'package:teampilot/pages/config/storage_dialogs.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_cleanup_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_maintenance_settings_store.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';
import 'package:teampilot/utils/ui/app_keys.dart';

import '../../services/storage_maintenance/storage_test_specs.dart';
import '../../support/in_memory_filesystem.dart';

class _EmptyCatalog implements SessionCatalogPort {
  @override
  Future<List<Workspace>> loadWorkspaces() async => [];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      [];

  @override
  Future<void> deleteSession(String sessionId) async {}
}

/// Exposes [emit] so a test can start the section from a pre-seeded state.
class _SeedCubit extends StorageMaintenanceCubit {
  _SeedCubit({
    required super.scanService,
    required super.cleanupService,
    required super.settingsStore,
  });

  void seed(StorageMaintenanceState state) => emit(state);
}

_SeedCubit _seededCubit() {
  final storage = HomeStorage.forTesting(
    filesystem: InMemoryFilesystem(),
    paths: const AppPaths('/root'),
  );
  final catalog = _EmptyCatalog();
  return _SeedCubit(
    scanService: StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: (_) => false,
      rules: testStorageRules,
    ),
    cleanupService: StorageCleanupService(
      storage: storage,
      catalog: catalog,
      isBusy: (_) => false,
      rules: testStorageRules,
    ),
    settingsStore: StorageMaintenanceSettingsStore(storage: storage),
  );
}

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

StorageUsage _emptyUsage() => StorageUsage(
  sessions: const [],
  totalBytes: 0,
  runtimeLogBytes: 0,
  cliCacheBytes: 0,
  measurable: true,
  scannedAt: DateTime.utc(2026, 12, 11),
);

Widget _host(
  StorageMaintenanceState state, {
  void Function(StorageCategory, bool)? onToggle,
  ValueChanged<int>? onCutoff,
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
        onCutoff: onCutoff ?? (_) {},
        onRefresh: () {},
        onRecalculate: onRecalculate ?? () {},
        onClean: onClean ?? () {},
        onAutoChanged: (_) {},
        onToggleExpanded: () {},
      ),
    ),
  );
}

Widget _sectionHost(StorageMaintenanceCubit cubit) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: BlocProvider<StorageMaintenanceCubit>.value(
        value: cubit,
        child: const StorageConfigSection(),
      ),
    ),
  );
}

Widget _dialogHost(Future<void> Function(BuildContext) open) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => open(context),
          child: const Text('open'),
        ),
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

  testWidgets('shows the scanned size while a session is in flight', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(
          phase: StoragePhase.scanning,
          scanProgress: const StorageScanProgress(
            stage: StorageScanStage.measuring,
            done: 0,
            total: 10,
            bytes: 2048,
          ),
        ),
      ),
    );

    expect(find.textContaining('2.0 KB scanned'), findsOneWidget);
    // The bar stays determinate at 0; the byte counter is what moves.
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0);
  });

  testWidgets('shows the cleanup scope hint only outside the empty state', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(phase: StoragePhase.ready, usage: _usage()),
      ),
    );
    expect(
      find.text('The selected range applies to all three categories.'),
      findsOneWidget,
    );

    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(
          phase: StoragePhase.ready,
          usage: _emptyUsage(),
        ),
      ),
    );
    expect(
      find.text('The selected range applies to all three categories.'),
      findsNothing,
    );
  });

  testWidgets('renders category and auto-clean rows as TpPreferenceRow', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(phase: StoragePhase.ready, usage: _usage()),
      ),
    );

    expect(find.byType(TpPreferenceRow), findsNWidgets(4));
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

    final button = tester.widget<TpButton>(
      find.byKey(AppKeys.storageCleanupButton),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('cutoff chips change only the cutoff, never a category', (
    tester,
  ) async {
    int? cutoff;
    var toggled = false;
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(
          phase: StoragePhase.ready,
          usage: _usage(),
          selected: const {StorageCategory.runtimeLogs},
        ),
        onCutoff: (days) => cutoff = days,
        onToggle: (_, __) => toggled = true,
      ),
    );

    final chip = tester.widget<ChoiceChip>(find.byType(ChoiceChip).first);
    expect(chip.onSelected, isNotNull);
    final styles = TpTextStyles.of(
      tester.element(find.byType(ChoiceChip).first),
    );
    expect(chip.labelStyle, styles.sm);

    await tester.tap(find.byType(ChoiceChip).first);
    await tester.pump();

    expect(cutoff, 7);
    expect(toggled, isFalse);
  });

  testWidgets('keeps the cutoff chips enabled when old sessions are checked', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(
          phase: StoragePhase.ready,
          usage: _usage(),
          selected: const {StorageCategory.oldSessions},
        ),
      ),
    );

    final chip = tester.widget<ChoiceChip>(find.byType(ChoiceChip).first);
    expect(chip.onSelected, isNotNull);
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

  testWidgets('renders an empty state when no sessions are measured', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        StorageMaintenanceState(
          phase: StoragePhase.ready,
          usage: _emptyUsage(),
        ),
      ),
    );

    expect(find.byType(TpEmptyState), findsOneWidget);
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

  testWidgets('confirm dialog uses the Tp dialog shell', (tester) async {
    bool? accepted;
    await tester.pumpWidget(
      _dialogHost((context) async {
        accepted = await showStorageCleanupConfirm(
          context,
          sessions: 2,
          size: '2.0 KB',
          includeSessions: true,
        );
      }),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(TpDialog), findsOneWidget);
    expect(find.byKey(AppKeys.storageConfirmDialog), findsOneWidget);

    await tester.tap(find.byKey(AppKeys.storageConfirmDeleteButton));
    await tester.pumpAndSettle();

    expect(accepted, isTrue);
  });

  testWidgets('custom days prompt rejects 0 and 9999 and accepts 120', (
    tester,
  ) async {
    int? days;
    await tester.pumpWidget(
      _dialogHost((context) async {
        days = await showStorageCutoffDialog(context, 30);
      }),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(TpTextPromptDialog), findsOneWidget);

    Future<void> submit(String value) async {
      await tester.enterText(find.byType(TextField), value);
      await tester.tap(
        find.descendant(
          of: find.byType(TpTextPromptDialog),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
    }

    await submit('0');
    expect(find.byType(TpTextPromptDialog), findsOneWidget);
    expect(days, isNull);

    await submit('9999');
    expect(find.byType(TpTextPromptDialog), findsOneWidget);
    expect(days, isNull);

    await submit('120');
    expect(find.byType(TpTextPromptDialog), findsNothing);
    expect(days, 120);
  });

  testWidgets('entry clears a pre-seeded old-sessions selection', (
    tester,
  ) async {
    final cubit = _seededCubit()
      ..seed(
        StorageMaintenanceState(
          phase: StoragePhase.ready,
          usage: _usage(),
          selected: const {
            StorageCategory.oldSessions,
            StorageCategory.runtimeLogs,
            StorageCategory.cliCaches,
          },
        ),
      );

    await tester.pumpWidget(_sectionHost(cubit));
    await tester.pump();

    final oldSessionsCheckbox = tester.widget<Checkbox>(
      find.byType(Checkbox).first,
    );
    expect(oldSessionsCheckbox.value, isFalse);
    expect(cubit.state.selected, StorageMaintenanceCubit.defaultSelection);

    final button = tester.widget<TpButton>(
      find.byKey(AppKeys.storageCleanupButton),
    );
    expect(button.onPressed, isNotNull);
  });
}
