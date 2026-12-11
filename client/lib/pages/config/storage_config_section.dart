import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/storage_maintenance_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/storage_maintenance/storage_usage_models.dart';
import '../../utils/ui/app_keys.dart';
import '../../utils/ui/format_bytes.dart';
import 'storage_category_rows.dart';
import 'storage_dialogs.dart';
import 'storage_section_controls.dart';
import 'storage_session_list.dart';

/// Settings → Storage.
///
/// Reads the shell-hoisted [StorageMaintenanceCubit] so a running scan keeps
/// reporting to the status bar after this page is popped. The first scan is
/// started lazily from `initState` (post-frame) to keep boot cheap.
class StorageConfigSection extends StatefulWidget {
  const StorageConfigSection({this.showHeading = true, super.key});

  final bool showHeading;

  @override
  State<StorageConfigSection> createState() => _StorageConfigSectionState();
}

class _StorageConfigSectionState extends State<StorageConfigSection> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final cubit = context.read<StorageMaintenanceCubit>();
      cubit.resetSelection();
      cubit.ensureLoaded();
    });
  }

  @override
  Widget build(BuildContext context) {
    return _StorageConfigBody(showHeading: widget.showHeading);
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
    final spacing = context.tpSpacing;
    final usage = state.usage;
    final oldSelected = state.selected.contains(StorageCategory.oldSessions);
    final candidates =
        usage?.oldSessionCandidates(state.cutoffDays) ?? const [];
    final isEmpty =
        usage != null &&
        usage.sessionCount == 0 &&
        state.phase != StoragePhase.scanning;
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
                    padding: EdgeInsets.fromLTRB(
                      spacing.lg,
                      0,
                      spacing.lg,
                      spacing.xs,
                    ),
                    child: Text(
                      l10n.settingsSubtitle,
                      style: TpTextStyles.of(context).smMediumColored(
                        Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    spacing.lg,
                    spacing.md,
                    spacing.lg,
                    spacing.sm,
                  ),
                  child: isEmpty
                      ? TpEmptyState(
                          icon: Icons.inbox_outlined,
                          title: l10n.emptyTitle,
                          hint: l10n.emptyBody,
                        )
                      : StorageHeaderBlock(state: state),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    spacing.lg,
                    0,
                    spacing.lg,
                    spacing.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      StorageCutoffChips(state: state, onCutoff: onCutoff),
                      if (!isEmpty && state.usage != null) ...[
                        SizedBox(height: spacing.xs),
                        Text(
                          l10n.cleanupScope,
                          style: TpTextStyles.of(context).smColored(
                            Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                StorageCategoryRow(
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
                  expandButton: candidates.isEmpty
                      ? null
                      : Tooltip(
                          message: state.expanded
                              ? l10n.collapseSessions
                              : l10n.expandSessions(count: candidates.length),
                          child: TpButton(
                            key: AppKeys.storageSessionListToggle,
                            variant: TpButtonVariant.ghost,
                            size: TpControlSize.small,
                            onPressed: onToggleExpanded,
                            child: Icon(
                              state.expanded
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                            ),
                          ),
                        ),
                ),
                if (state.expanded && candidates.isNotEmpty)
                  StorageSessionList(
                    sessions: candidates,
                    measurable: state.measurable,
                  ),
                StorageCategoryRow(
                  title: l10n.categoryRuntimeLogs,
                  subtitle: l10n.categoryRuntimeLogsSubtitle(
                    cutoff: _cutoffLabel(context, state.cutoffDays),
                  ),
                  bytes: state.categoryBytes(StorageCategory.runtimeLogs),
                  measurable: state.measurable,
                  selected: state.selected.contains(
                    StorageCategory.runtimeLogs,
                  ),
                  onChanged: (value) =>
                      onToggleCategory(StorageCategory.runtimeLogs, value),
                ),
                StorageCategoryRow(
                  title: l10n.categoryCliCaches,
                  subtitle: l10n.categoryCliCachesSubtitle(
                    cutoff: _cutoffLabel(context, state.cutoffDays),
                  ),
                  bytes: state.categoryBytes(StorageCategory.cliCaches),
                  measurable: state.measurable,
                  selected: state.selected.contains(StorageCategory.cliCaches),
                  onChanged: (value) =>
                      onToggleCategory(StorageCategory.cliCaches, value),
                ),
                if (state.lastReport != null)
                  StorageResultBanner(report: state.lastReport!),
                StorageActionFooter(
                  state: state,
                  onRefresh: onRefresh,
                  onRecalculate: onRecalculate,
                  onClean: onClean,
                ),
              ],
            ),
          ),
          SizedBox(height: spacing.md),
          StorageAutoCleanCard(
            autoEnabled: state.autoEnabled,
            lastAutoRunAt: state.lastAutoRunAt,
            onChanged: onAutoChanged,
          ),
        ],
      ),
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
