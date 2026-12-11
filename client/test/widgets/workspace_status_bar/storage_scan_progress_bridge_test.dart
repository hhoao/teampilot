import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/progress_activity_cubit.dart';
import 'package:teampilot/cubits/storage_maintenance_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/progress_activity.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/services/notification/notification_recorder.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_cleanup_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_maintenance_settings_store.dart';
import 'package:teampilot/services/storage_maintenance/storage_path_rules.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';
import 'package:teampilot/widgets/workspace_status_bar/storage_scan_progress_bridge.dart';

import '../../support/in_memory_filesystem.dart';

class _Recorder implements NotificationRecorder {
  @override
  void record({
    required String message,
    required TpToastVariant variant,
    String title = '',
    String payload = '',
  }) {}
}

class _RecordingProgressCubit extends ProgressActivityCubit {
  _RecordingProgressCubit() : super(historyRecorder: _Recorder());

  final List<ProgressActivityPhase> outcomes = [];

  @override
  void complete(
    String id, {
    required ProgressActivityPhase outcome,
    String? errorMessage,
    String? historyTitle,
    String? historyMessage,
    String? historyPayload,
    bool recordHistory = true,
  }) {
    outcomes.add(outcome);
    super.complete(
      id,
      outcome: outcome,
      errorMessage: errorMessage,
      historyTitle: historyTitle,
      historyMessage: historyMessage,
      historyPayload: historyPayload,
      recordHistory: recordHistory,
    );
  }
}

class _NoopCatalog implements SessionCatalogPort {
  @override
  Future<List<Workspace>> loadWorkspaces() async => const [];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      const [];

  @override
  Future<void> deleteSession(String sessionId) async {}
}

/// Lets the test drive arbitrary states and observe [cancelScan] calls.
class _TestStorageCubit extends StorageMaintenanceCubit {
  _TestStorageCubit(HomeStorage storage)
    : super(
        scanService: StorageScanService(
          storage: storage,
          catalog: _NoopCatalog(),
          isBusy: (_) => false,
          rules: const StoragePathRules(toolIds: {}),
        ),
        cleanupService: StorageCleanupService(
          storage: storage,
          catalog: _NoopCatalog(),
          isBusy: (_) => false,
          rules: const StoragePathRules(toolIds: {}),
        ),
        settingsStore: StorageMaintenanceSettingsStore(storage: storage),
      );

  int cancelCalls = 0;

  void push(StorageMaintenanceState state) => emit(state);

  @override
  void cancelScan() {
    cancelCalls++;
    super.cancelScan();
  }
}

void main() {
  testWidgets('projects a storage scan into the global progress activities', (
    tester,
  ) async {
    final storage = HomeStorage.forTesting(
      filesystem: InMemoryFilesystem(),
      paths: const AppPaths('/root'),
    );
    final storageCubit = _TestStorageCubit(storage);
    final progressCubit = _RecordingProgressCubit();
    addTearDown(() async {
      await storageCubit.close();
      await progressCubit.close();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<StorageMaintenanceCubit>.value(value: storageCubit),
          BlocProvider<ProgressActivityCubit>.value(value: progressCubit),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: const StorageScanProgressBridge(child: SizedBox()),
        ),
      ),
    );

    storageCubit.push(
      const StorageMaintenanceState(
        phase: StoragePhase.scanning,
        scanProgress: StorageScanProgress(
          stage: StorageScanStage.enumerating,
          done: 1,
          total: 4,
          bytes: 0,
        ),
      ),
    );
    await tester.pump();

    expect(progressCubit.state.activities, hasLength(1));
    final activity = progressCubit.state.activities.single;
    expect(activity.id, StorageScanProgressBridge.activityId);
    expect(activity.kind, ProgressActivityKind.storageScan);
    expect(activity.title, 'Storage scan');
    expect(activity.subtitle, 'Enumerating sessions 1/4');
    expect(activity.fraction, 0.25);
    expect(activity.cancellable, isTrue);

    storageCubit.push(
      const StorageMaintenanceState(
        phase: StoragePhase.scanning,
        scanProgress: StorageScanProgress(
          stage: StorageScanStage.measuring,
          done: 2,
          total: 4,
          bytes: 0,
        ),
      ),
    );
    await tester.pump();

    expect(progressCubit.state.activities.single.subtitle, 'Calculating 2/4');
    expect(progressCubit.state.activities.single.fraction, 0.5);

    progressCubit.requestCancel(StorageScanProgressBridge.activityId);
    await tester.pump();

    expect(storageCubit.cancelCalls, 1);
    expect(progressCubit.outcomes, [ProgressActivityPhase.cancelled]);
    expect(progressCubit.state.activities, isEmpty);
  });
}
