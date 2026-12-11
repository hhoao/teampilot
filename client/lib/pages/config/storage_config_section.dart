import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/chat_cubit.dart';
import '../../cubits/storage_maintenance_cubit.dart';
import '../../cubits/workbench/workbench_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../repositories/session_repository.dart';
import '../../services/storage/home_storage.dart';
import '../../services/storage_maintenance/session_catalog_port.dart';
import '../../services/storage_maintenance/storage_cleanup_service.dart';
import '../../services/storage_maintenance/storage_maintenance_settings_store.dart';
import '../../services/storage_maintenance/storage_path_rules.dart';
import '../../services/storage_maintenance/storage_scan_cursor_store.dart';
import '../../services/storage_maintenance/storage_scan_service.dart';
import '../../services/storage_maintenance/storage_scan_worker_client.dart';
import '../../services/storage_maintenance/storage_usage_models.dart';
import '../../utils/logging/logger.dart';
import '../../utils/ui/app_keys.dart';
import '../../utils/ui/format_bytes.dart';
import '../../widgets/cli/agent_catalog_scope.dart';
import 'storage_dialogs.dart';
import 'storage_session_list.dart';

/// Settings → Storage.
class StorageConfigSection extends StatelessWidget {
  const StorageConfigSection({this.showHeading = true, super.key});

  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) {
        final storage = context.read<HomeStorage>();
        final catalog = SessionRepositoryCatalog(
          context.read<SessionRepository>(),
        );
        final chat = context.read<ChatCubit>();
        final workbench = context.read<WorkbenchCubit>();
        final catalogRegistry = AgentCatalogScope.read(context);
        if (catalogRegistry == null) {
          appLogger.w(
            'StorageConfigSection: no AgentCatalogScope above the section; '
            'cleanup path rules get no tool ids and classify nothing.',
          );
        }
        final toolIds = catalogRegistry == null
            ? const <String>{}
            : {
                for (final definition in catalogRegistry.all)
                  definition.id.value,
              };
        final rules = StoragePathRules(toolIds: toolIds);
        bool isBusy(String sessionId) =>
            chat.isSessionRunning(sessionId) ||
            workbench.openSessionIds().contains(sessionId);
        return StorageMaintenanceCubit(
          scanService: StorageScanService(
            storage: storage,
            catalog: catalog,
            isBusy: isBusy,
            rules: rules,
            cursorStore: JsonStorageScanCursorStore(
              fs: storage.fs,
              filePath: storage.paths.storageScanCursorsJson,
            ),
            workerClient: StorageScanWorkerClient(),
          ),
          cleanupService: StorageCleanupService(
            storage: storage,
            catalog: catalog,
            isBusy: isBusy,
            rules: rules,
          ),
          settingsStore: StorageMaintenanceSettingsStore(storage: storage),
        )..load();
      },
      child: _StorageConfigBody(showHeading: showHeading),
    );
  }
}

class _StorageConfigBody extends StatelessWidget {
  const _StorageConfigBody({required this.showHeading});

  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<StorageMaintenanceCubit, StorageMaintenanceState>(
      builder: (context, state) {
        final cubit = context.read<StorageMaintenanceCubit>();
        return StorageMaintenanceView(
          state: state,
          showHeading: showHeading,
          onToggleCategory: cubit.toggleCategory,
          onCutoff: cubit.setCutoffDays,
          onRefresh: cubit.refresh,
          onRecalculate: cubit.recalculate,
          onAutoChanged: cubit.setAutoEnabled,
          onToggleExpanded: cubit.toggleExpanded,
          onClean: () => _confirmAndClean(context, state),
        );
      },
    );
  }

  Future<void> _confirmAndClean(
    BuildContext context,
    StorageMaintenanceState state,
  ) async {
    final cubit = context.read<StorageMaintenanceCubit>();
    final size = state.measurable
        ? formatBytesSize(state.selectedBytes.toDouble())
        : '—';
    final accepted = await showStorageCleanupConfirm(
      context,
      sessions: state.selected.contains(StorageCategory.oldSessions)
          ? state.oldSessionCount
          : 0,
      size: size,
      includeSessions: state.selected.contains(StorageCategory.oldSessions),
    );
    if (!accepted) return;
    await cubit.runCleanup();
  }
}

/// Pure view over [StorageMaintenanceState]; pumped directly by widget tests.
class StorageMaintenanceView extends StatelessWidget {
  const StorageMaintenanceView({
    required this.state,
    required this.showHeading,
    required this.onToggleCategory,
    required this.onCutoff,
    required this.onRefresh,
    required this.onRecalculate,
    required this.onClean,
    required this.onAutoChanged,
    required this.onToggleExpanded,
    super.key,
  });

  final StorageMaintenanceState state;
  final bool showHeading;
  final void Function(StorageCategory category, bool selected) onToggleCategory;
  final ValueChanged<int> onCutoff;
  final VoidCallback onRefresh;
  final VoidCallback onRecalculate;
  final VoidCallback onClean;
  final ValueChanged<bool> onAutoChanged;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.storage;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final usage = state.usage;
    final oldSelected = state.selected.contains(StorageCategory.oldSessions);
    final candidates =
        usage?.oldSessionCandidates(state.cutoffDays) ?? const [];
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCard.outlined(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHeading) ...[
                  TpSectionHeader(title: l10n.settingsTitle),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                    child: Text(
                      l10n.settingsSubtitle,
                      style: styles.smMediumColored(cs.onSurfaceVariant),
                    ),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _headerText(context),
                        style: styles.lgColored(cs.onSurface),
                      ),
                      if (state.phase == StoragePhase.scanning &&
                          state.scanProgress != null) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: state.scanProgress!.total == 0
                              ? null
                              : state.scanProgress!.done /
                                    state.scanProgress!.total,
                        ),
                      ],
                      if (state.phase == StoragePhase.ready &&
                          state.cacheHits > 0) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.cacheReused(count: state.cacheHits),
                          style: styles.smColored(cs.onSurfaceVariant),
                        ),
                      ],
                      if (usage != null && !usage.measurable) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.remoteNoSizes,
                          style: styles.smColored(cs.onSurfaceVariant),
                        ),
                      ],
                      if (state.phase == StoragePhase.failed) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.scanFailed,
                          style: styles.smColored(cs.error),
                        ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final days in const [7, 30, 90, 365])
                        ChoiceChip(
                          label: Text(_cutoffLabel(context, days)),
                          selected: state.cutoffDays == days,
                          onSelected: oldSelected
                              ? (_) => onCutoff(days)
                              : null,
                        ),
                      ChoiceChip(
                        label: Text(l10n.cutoffMore),
                        selected: !const [
                          7,
                          30,
                          90,
                          365,
                        ].contains(state.cutoffDays),
                        onSelected: oldSelected
                            ? (_) async {
                                final days = await showStorageCutoffDialog(
                                  context,
                                  state.cutoffDays,
                                );
                                if (days != null) onCutoff(days);
                              }
                            : null,
                      ),
                    ],
                  ),
                ),
                _CategoryRow(
                  title: l10n.categoryOldSessions,
                  subtitle: l10n.categoryOldSessionsSubtitle(
                    count: candidates.length,
                    cutoff: _cutoffLabel(context, state.cutoffDays),
                  ),
                  bytes: state.categoryBytes(StorageCategory.oldSessions),
                  measurable: state.measurable,
                  selected: oldSelected,
                  onChanged: (value) =>
                      onToggleCategory(StorageCategory.oldSessions, value),
                  trailing: candidates.isEmpty
                      ? null
                      : TextButton(
                          key: AppKeys.storageSessionListToggle,
                          onPressed: onToggleExpanded,
                          child: Text(
                            state.expanded
                                ? l10n.collapseSessions
                                : l10n.expandSessions(count: candidates.length),
                          ),
                        ),
                ),
                if (state.expanded && candidates.isNotEmpty)
                  StorageSessionList(
                    sessions: candidates,
                    measurable: state.measurable,
                  ),
                _CategoryRow(
                  title: l10n.categoryRuntimeLogs,
                  subtitle: l10n.categoryRuntimeLogsSubtitle,
                  bytes: state.categoryBytes(StorageCategory.runtimeLogs),
                  measurable: state.measurable,
                  selected: state.selected.contains(
                    StorageCategory.runtimeLogs,
                  ),
                  onChanged: (value) =>
                      onToggleCategory(StorageCategory.runtimeLogs, value),
                ),
                _CategoryRow(
                  title: l10n.categoryCliCaches,
                  subtitle: l10n.categoryCliCachesSubtitle,
                  bytes: state.categoryBytes(StorageCategory.cliCaches),
                  measurable: state.measurable,
                  selected: state.selected.contains(StorageCategory.cliCaches),
                  onChanged: (value) =>
                      onToggleCategory(StorageCategory.cliCaches, value),
                ),
                if (state.lastReport != null)
                  _ReportBanner(report: state.lastReport!),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: Row(
                    children: [
                      TextButton(
                        key: AppKeys.storageRefreshButton,
                        onPressed: state.busy ? null : onRefresh,
                        child: Text(l10n.refresh),
                      ),
                      const SizedBox(width: 4),
                      TextButton(
                        key: AppKeys.storageRecalculateButton,
                        onPressed: state.busy ? null : onRecalculate,
                        child: Text(l10n.recalculate),
                      ),
                      const Spacer(),
                      FilledButton(
                        key: AppKeys.storageCleanupButton,
                        onPressed: state.canClean ? onClean : null,
                        child: Text(
                          state.phase == StoragePhase.cleaning
                              ? l10n.cleaning(
                                  done: state.cleanupProgress?.done ?? 0,
                                  total: state.cleanupProgress?.total ?? 0,
                                )
                              : l10n.clean,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TpCard.outlined(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.autoTitle,
                          style: styles.lgColored(cs.onSurface),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          l10n.autoSubtitle,
                          style: styles.smColored(cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          state.lastAutoRunAt == 0
                              ? l10n.autoNever
                              : l10n.autoLastRun(
                                  date: _formatDate(state.lastAutoRunAt),
                                ),
                          style: styles.smColored(cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    key: AppKeys.storageAutoCleanSwitch,
                    value: state.autoEnabled,
                    onChanged: onAutoChanged,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _headerText(BuildContext context) {
    final l10n = context.l10n.storage;
    final usage = state.usage;
    final sessions = usage?.sessionCount ?? 0;
    if (state.phase == StoragePhase.scanning && state.scanProgress != null) {
      final progress = state.scanProgress!;
      return progress.stage == StorageScanStage.enumerating
          ? l10n.enumerating(done: progress.done, total: progress.total)
          : l10n.scanning(done: progress.done, total: progress.total);
    }
    if (usage == null) return l10n.scanning(done: 0, total: 0);
    if (!usage.measurable) return l10n.headerTotalRemote(sessions: sessions);
    return l10n.headerTotal(
      size: formatBytesSize(usage.totalBytes.toDouble()),
      sessions: sessions,
    );
  }

  String _cutoffLabel(BuildContext context, int days) {
    final l10n = context.l10n.storage;
    return switch (days) {
      7 => l10n.cutoff7,
      30 => l10n.cutoff30,
      90 => l10n.cutoff90,
      365 => l10n.cutoff365,
      _ => l10n.cutoffDays(days: days),
    };
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.title,
    required this.subtitle,
    required this.bytes,
    required this.measurable,
    required this.selected,
    required this.onChanged,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final int bytes;
  final bool measurable;
  final bool selected;
  final ValueChanged<bool> onChanged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 20, 4),
      child: Row(
        children: [
          Checkbox(
            value: selected,
            onChanged: (value) => onChanged(value ?? false),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: styles.smMediumColored(cs.onSurface)),
                const SizedBox(height: 2),
                Text(subtitle, style: styles.smColored(cs.onSurfaceVariant)),
              ],
            ),
          ),
          if (trailing != null) trailing!,
          const SizedBox(width: 8),
          Text(
            measurable ? formatBytesSize(bytes.toDouble()) : '—',
            style: styles.smColored(cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _ReportBanner extends StatelessWidget {
  const _ReportBanner({required this.report});

  final CleanupReport report;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.storage;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.reportReleased(
              size: formatBytesSize(report.releasedBytes.toDouble()),
            ),
            style: styles.smMediumColored(cs.primary),
          ),
          if (report.skippedBusy > 0)
            Text(
              l10n.reportSkippedBusy(count: report.skippedBusy),
              style: styles.smColored(cs.onSurfaceVariant),
            ),
          if (report.failures.isNotEmpty)
            Text(
              l10n.reportFailures(count: report.failures.length),
              style: styles.smColored(cs.error),
            ),
        ],
      ),
    );
  }
}

String _formatDate(int milliseconds) {
  final date = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}
