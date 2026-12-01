import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/managed_provider_cubit.dart';
import '../../cubits/managed_provider_usage_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/managed_provider.dart';
import '../../models/managed_provider_usage_status_bar_preferences.dart';
import '../../models/provider_usage_snapshot.dart';
import '../../services/provider_usage/managed_provider_usage_status_bar.dart';
import '../workspace_status_bar/workspace_status_bar.dart';
import 'managed_provider_brand_icon.dart';
import 'managed_provider_usage_panel.dart';

/// Lower-left cached usage summaries and their refresh/navigation panel.
class ManagedProviderUsageStatusItem implements WorkspaceStatusBarItem {
  const ManagedProviderUsageStatusItem({this.onManage});

  final VoidCallback? onManage;

  @override
  String get id => 'managed-provider-usage';

  @override
  Widget buildSegment(BuildContext context, {required bool compact}) =>
      _ManagedProviderUsageStatusSegment(compact: compact, onManage: onManage);
}

class _ManagedProviderUsageStatusSegment extends StatefulWidget {
  const _ManagedProviderUsageStatusSegment({
    required this.compact,
    required this.onManage,
  });

  final bool compact;
  final VoidCallback? onManage;

  @override
  State<_ManagedProviderUsageStatusSegment> createState() =>
      _ManagedProviderUsageStatusSegmentState();
}

class _ManagedProviderUsageStatusSegmentState
    extends State<_ManagedProviderUsageStatusSegment> {
  final _popover = TpPopoverController();

  @override
  void dispose() {
    _popover.dispose();
    super.dispose();
  }

  void _onStatusTap(BuildContext context, {required bool hasProviders}) {
    if (hasProviders &&
        !context.read<ManagedProviderUsageCubit>().state.isRefreshing) {
      unawaited(context.read<ManagedProviderUsageCubit>().refreshAll());
    }
    _popover.toggle();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ManagedProviderCubit, ManagedProviderState>(
      buildWhen: (previous, next) =>
          previous.providers != next.providers ||
          previous.status != next.status,
      builder: (context, providerState) {
        return BlocBuilder<
          ManagedProviderUsageCubit,
          ManagedProviderUsageState
        >(
          buildWhen: (previous, next) =>
              previous.snapshots != next.snapshots ||
              previous.status != next.status ||
              previous.isRefreshing != next.isRefreshing ||
              previous.statusBar != next.statusBar,
          builder: (context, usageState) {
            final providers = providerState.enabledProviders;
            final preferences = resolveManagedProviderUsageStatusBar(
              enabledProviders: providers,
              currentSnapshots: usageState.snapshots,
              previousSnapshots: usageState.snapshots,
              currentPreferences: usageState.statusBar,
            );
            final summary = _Summary.from(
              context,
              providers,
              usageState,
              preferences: preferences,
            );
            final cs = Theme.of(context).colorScheme;
            return Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: TpActionMenuAnchor(
                  controller: _popover,
                  fixedPanelWidth: ManagedProviderUsagePanel.panelWidth,
                  padding: EdgeInsets.zero,
                  closeOnTapOutside: true,
                  transitionDuration: Duration.zero,
                  anchor: const TpAnchor(
                    childAlignment: Alignment.bottomLeft,
                    overlayAlignment: Alignment.topLeft,
                    offset: Offset(0, -8),
                  ),
                  popoverBuilder: (context, menu) => ManagedProviderUsagePanel(
                    onManage: () {
                      menu.close();
                      widget.onManage?.call();
                    },
                    onRefresh: () {
                      if (!usageState.isRefreshing) {
                        unawaited(
                          context
                              .read<ManagedProviderUsageCubit>()
                              .refreshAll(),
                        );
                      }
                    },
                  ),
                  child: Tooltip(
                    message: summary.tooltip,
                    child: Semantics(
                      button: true,
                      label: summary.tooltip,
                      child: TpHover(
                        key: const Key('managed-provider-usage-status-item'),
                        onTap: () => _onStatusTap(
                          context,
                          hasProviders: providers.isNotEmpty,
                        ),
                        borderRadius: BorderRadius.circular(6),
                        backgroundColor: cs.onSurface.withValues(alpha: 0.08),
                        hoverColor: cs.onSurface.withValues(alpha: 0.06),
                        padding: EdgeInsets.symmetric(
                          horizontal: widget.compact ? 6 : 8,
                        ),
                        child: _SummaryContent(summary: summary),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _SummaryContent extends StatelessWidget {
  const _SummaryContent({required this.summary});

  final _Summary summary;

  @override
  Widget build(BuildContext context) {
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final multiple = summary.providers.length > 1;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (summary.providers.isEmpty) ...[
          if (summary.loading)
            const SizedBox.square(
              dimension: 13,
              child: Center(
                child: SizedBox.square(
                  dimension: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                ),
              ),
            )
          else
            Icon(
              Icons.account_balance_wallet_outlined,
              size: 13,
              color: cs.onSurfaceVariant,
            ),
          const SizedBox(width: 4),
          Text(summary.emptyLabel, style: styles.xs.copyWith(height: 1)),
        ],
        for (var i = 0; i < summary.providers.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          _ProviderSummaryContent(
            summary: summary.providers[i],
            loading: summary.loading,
            multiple: multiple,
          ),
        ],
      ],
    );
    if (!multiple) return content;
    return LayoutBuilder(
      builder: (context, constraints) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: constraints.maxWidth),
        child: SingleChildScrollView(
          key: const Key('managed-provider-usage-status-scroll'),
          scrollDirection: Axis.horizontal,
          child: content,
        ),
      ),
    );
  }
}

class _ProviderSummaryContent extends StatelessWidget {
  const _ProviderSummaryContent({
    required this.summary,
    required this.loading,
    required this.multiple,
  });

  final _ProviderSummary summary;
  final bool loading;
  final bool multiple;

  @override
  Widget build(BuildContext context) {
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final suffix = multiple ? '-${summary.provider.id}' : '';
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (loading)
          const SizedBox.square(
            dimension: 13,
            child: Center(
              child: SizedBox.square(
                dimension: 12,
                child: CircularProgressIndicator(strokeWidth: 1.5),
              ),
            ),
          )
        else
          KeyedSubtree(
            key: Key('managed-provider-brand-${summary.provider.id}'),
            child: ManagedProviderBrandMark(
              provider: summary.provider,
              size: 13,
            ),
          ),
        if (summary.warning && !loading) ...[
          const SizedBox(width: 2),
          Icon(
            Icons.warning_amber_rounded,
            key: Key('managed-provider-usage-warning$suffix'),
            size: 13,
            color: cs.error,
          ),
        ],
        const SizedBox(width: 4),
        Text(
          key: Key('managed-provider-usage-status-label$suffix'),
          summary.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: styles.xs.copyWith(
            color: summary.warning ? cs.error : cs.onSurfaceVariant,
            height: 1,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _Summary {
  const _Summary({
    required this.providers,
    required this.emptyLabel,
    required this.tooltip,
    required this.loading,
  });

  final List<_ProviderSummary> providers;
  final String emptyLabel;
  final String tooltip;
  final bool loading;

  factory _Summary.from(
    BuildContext context,
    List<ManagedProvider> providers,
    ManagedProviderUsageState usageState, {
    required ManagedProviderUsageStatusBarPreferences preferences,
  }) {
    final l10n = context.l10n;
    if (providers.isEmpty) {
      return _Summary(
        providers: const [],
        emptyLabel: l10n.managedProviders.add,
        tooltip: l10n.managedProviders.emptyHint,
        loading: usageState.status == ManagedProviderUsageLoadStatus.loading,
      );
    }
    final byId = {for (final provider in providers) provider.id: provider};
    final displayProviders = <ManagedProvider>[
      for (final id in preferences.providerIds)
        if (byId[id] case final provider?) provider,
    ];
    final loading =
        usageState.isRefreshing ||
        (usageState.status == ManagedProviderUsageLoadStatus.loading &&
            usageState.snapshots.isEmpty);
    final summaries = [
      for (final provider in displayProviders)
        _ProviderSummary(
          provider: provider,
          label: _singleLabel(provider, usageState),
          warning: _isWarning(usageState.snapshotFor(provider.id)?.status),
        ),
    ];
    final hasWarning = summaries.any((summary) => summary.warning);
    return _Summary(
      providers: List.unmodifiable(summaries),
      emptyLabel: l10n.managedProviders.add,
      tooltip: hasWarning
          ? '${l10n.managedProviders.title} · ${l10n.managedProviders.queryFailed}'
          : [
              l10n.managedProviders.title,
              for (final summary in summaries)
                '${summary.provider.name}: ${summary.label}',
            ].join('\n'),
      loading: loading,
    );
  }

  static bool _isWarning(ProviderUsageStatus? status) =>
      status == ProviderUsageStatus.error ||
      status == ProviderUsageStatus.unsupported;

  static String _singleLabel(
    ManagedProvider provider,
    ManagedProviderUsageState usageState,
  ) {
    final measure = usageState.snapshotFor(provider.id)?.measures.firstOrNull;
    if (measure == null) return '—';
    var value = measure.remaining ?? measure.used ?? measure.total ?? '—';
    final places = provider.displayConfig.decimalPlaces;
    if (places != null && value != '—') value = _formatDecimal(value, places);
    final suffix = [
      if (measure.currency?.trim().isNotEmpty == true) measure.currency!,
      if (measure.unit?.trim().isNotEmpty == true) measure.unit!,
    ].join(' ');
    return suffix.isEmpty ? value : '$value $suffix';
  }

  static String _formatDecimal(String value, int places) {
    if (places < 0) return value;
    final negative = value.startsWith('-');
    final unsigned = negative ? value.substring(1) : value;
    final parts = unsigned.split('.');
    final whole = parts.first;
    final fraction = parts.length > 1 ? parts[1] : '';
    final normalized = places == 0
        ? whole
        : '$whole.${fraction.padRight(places, '0').substring(0, places)}';
    return negative ? '-$normalized' : normalized;
  }
}

class _ProviderSummary {
  const _ProviderSummary({
    required this.provider,
    required this.label,
    required this.warning,
  });

  final ManagedProvider provider;
  final String label;
  final bool warning;
}
