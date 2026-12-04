import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/resource_manager_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/resource_manager/resource_memory_format.dart';
import '../../services/resource_manager/resource_tree_merge.dart';
import 'resource_manager_tree.dart';
import 'resource_memory_sparkline.dart';

/// Open Resource Manager popover body (header, totals, tree, Space stub).
///
/// Layout mirrors Orca: header + totals are intrinsic; a fixed-height body
/// owns column headers + scrollable tree; Space sits below the body.
class ResourceManagerPanel extends StatelessWidget {
  const ResourceManagerPanel({this.onNavigateLeaf, super.key});

  /// Optional navigate hook (Task 9 wires workbench focus). Always closes panel.
  final void Function(ResourceTreeLeafVm leaf)? onNavigateLeaf;

  static const double panelWidth = 416;

  /// Fixed middle body height (Orca `h-[420px]`) so the popover does not jump
  /// as the session tree expands or collapses.
  static const double bodyHeight = 420;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ResourceManagerCubit, ResourceManagerState>(
      builder: (context, state) {
        final l10n = context.l10n;
        final styles = TpTextStyles.of(context);
        final cs = Theme.of(context).colorScheme;
        final cubit = context.read<ResourceManagerCubit>();
        final tree =
            state.tree ??
            const ResourceTreeViewModel(terminalCount: 0, groups: []);
        final snapshot = state.snapshot;
        final showColumnHeader = tree.groups.isNotEmpty || snapshot != null;

        return SizedBox(
          width: panelWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(
                hasError: state.error != null,
                onRefresh: cubit.refresh,
                onKillAll: () => unawaited(_confirmKillAll(context, cubit)),
              ),
              if (state.error != null)
                Padding(
                  key: const Key('resource-manager-error'),
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 14,
                        color: cs.error.withValues(alpha: 0.85),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          l10n.resource.managerMetricsError,
                          style: styles.xs.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
              _TotalsRow(state: state),
              SizedBox(
                key: const Key('resource-manager-body'),
                height: bodyHeight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showColumnHeader) const ResourceManagerColumnHeader(),
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ResourceManagerTree(
                              tree: tree,
                              includeColumnHeader: false,
                              onActivateLeaf: (leaf) {
                                onNavigateLeaf?.call(leaf);
                                cubit.closePanel();
                              },
                            ),
                            if (snapshot?.app != null ||
                                tree.hostedServices.isNotEmpty)
                              _AppRow(
                                appCpu: snapshot?.app?.cpu,
                                appMemory: snapshot?.app?.memoryBytes,
                                history: snapshot?.app?.history ?? const [],
                                hostedServices: tree.hostedServices,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const _SpaceStub(),
            ],
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.hasError,
    required this.onRefresh,
    required this.onKillAll,
  });

  final bool hasError;
  final Future<void> Function() onRefresh;
  final VoidCallback onKillAll;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
      child: Row(
        children: [
          Icon(Icons.memory, size: 14, color: cs.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              l10n.resource.managerPanelTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: styles.xs.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (hasError)
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: Icon(
                Icons.error_outline,
                size: 14,
                color: cs.error.withValues(alpha: 0.8),
              ),
            ),
          TpAnimatedIconButton(
            icon: Icons.refresh,
            tooltip: l10n.resource.managerRefresh,
            size: 26,
            iconSize: 14,
            compact: true,
            color: cs.onSurfaceVariant,
            onPressed: onRefresh,
          ),
          TpIconButton(
            icon: Icons.delete_outline,
            tooltip: l10n.resource.managerKillAll,
            size: 26,
            iconSize: 14,
            compact: true,
            color: cs.onSurfaceVariant,
            onTap: onKillAll,
          ),
        ],
      ),
    );
  }
}

class _TotalsRow extends StatelessWidget {
  const _TotalsRow({required this.state});

  final ResourceManagerState state;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final snapshot = state.snapshot;
    final totalCpu = state.tree?.totalCpu ?? snapshot?.totalCpu;
    final totalMemory = state.tree?.totalMemory ?? snapshot?.totalMemory;
    final hostPercent = snapshot?.host?.memoryUsagePercent;
    final history = snapshot?.totalMemoryHistory ?? const <int>[];

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 2,
              children: [
                Text(
                  formatResourceCpu(totalCpu),
                  style: styles.xs.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  formatResourceMemory(totalMemory),
                  style: styles.xs.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (hostPercent != null)
                  Text(
                    l10n.resource.managerSystemMemoryPercent(
                      percent: hostPercent.toStringAsFixed(0),
                    ),
                    style: styles.xs.copyWith(color: cs.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          if (history.isNotEmpty) ResourceMemorySparkline(samples: history),
        ],
      ),
    );
  }
}

class _AppRow extends StatefulWidget {
  const _AppRow({
    required this.appCpu,
    required this.appMemory,
    required this.history,
    this.hostedServices = const [],
  });

  final double? appCpu;
  final int? appMemory;
  final List<int> history;
  final List<ResourceTreeLeafVm> hostedServices;

  @override
  State<_AppRow> createState() => _AppRowState();
}

class _AppRowState extends State<_AppRow> {
  var _expanded = false;

  @override
  void initState() {
    super.initState();
    _expanded = widget.hostedServices.isNotEmpty;
  }

  @override
  void didUpdateWidget(covariant _AppRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hostedServices.isNotEmpty && oldWidget.hostedServices.isEmpty) {
      _expanded = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TpHover(
          onTap: () => setState(() => _expanded = !_expanded),
          hoverColor: cs.onSurface.withValues(alpha: 0.06),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Icon(
                _expanded ? Icons.expand_more : Icons.chevron_right,
                size: 16,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Text(
                  l10n.resource.managerAppProcess,
                  style: styles.xs.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (widget.history.length >= 2) ...[
                ResourceMemorySparkline(samples: widget.history),
                const SizedBox(width: 6),
              ],
              SizedBox(
                width: kResourceManagerCpuColumnWidth,
                child: Text(
                  formatResourceCpu(widget.appCpu),
                  textAlign: TextAlign.right,
                  softWrap: false,
                  maxLines: 1,
                  style: styles.xs.copyWith(
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              SizedBox(
                width: kResourceManagerMemoryColumnWidth,
                child: Text(
                  formatResourceMemory(widget.appMemory),
                  textAlign: TextAlign.right,
                  softWrap: false,
                  maxLines: 1,
                  style: styles.xs.copyWith(
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: kResourceManagerTrailingGutterWidth),
            ],
          ),
        ),
        if (_expanded)
          if (widget.hostedServices.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 0, 12, 6),
              child: Text(
                l10n.resource.managerAppProcess,
                style: styles.xs.copyWith(color: cs.onSurfaceVariant),
              ),
            )
          else
            for (final service in widget.hostedServices)
              _HostedServiceRow(service: service),
      ],
    );
  }
}

class _HostedServiceRow extends StatelessWidget {
  const _HostedServiceRow({required this.service});

  final ResourceTreeLeafVm service;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final dimmed = !service.connected;

    return TpHover(
      hoverColor: cs.onSurface.withValues(alpha: 0.06),
      padding: const EdgeInsets.fromLTRB(40, 3, 8, 3),
      child: Opacity(
        opacity: dimmed ? 0.55 : 1,
        child: Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: service.connected
                    ? const Color(0xFF22C55E)
                    : cs.onSurfaceVariant.withValues(alpha: 0.45),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                service.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: styles.xs,
              ),
            ),
            SizedBox(
              width: kResourceManagerCpuColumnWidth,
              child: Text(
                service.cpuDisplay,
                textAlign: TextAlign.right,
                softWrap: false,
                maxLines: 1,
                style: styles.xs.copyWith(
                  color: cs.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            SizedBox(
              width: kResourceManagerMemoryColumnWidth,
              child: Text(
                service.memoryDisplay,
                textAlign: TextAlign.right,
                softWrap: false,
                maxLines: 1,
                style: styles.xs.copyWith(
                  color: cs.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            SizedBox(
              width: kResourceManagerTrailingGutterWidth,
              child: TpIconButton(
                icon: Icons.close,
                tooltip: l10n.resource.managerKill,
                size: 22,
                iconSize: 12,
                compact: true,
                color: cs.onSurfaceVariant,
                onTap: () {
                  unawaited(
                    context.read<ResourceManagerCubit>().killLeaf(service.key),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpaceStub extends StatelessWidget {
  const _SpaceStub();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        color: cs.surfaceContainerHighest.withValues(alpha: 0.25),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Row(
          children: [
            Icon(Icons.storage_outlined, size: 14, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        l10n.resource.managerSpace,
                        style: styles.xs.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 6),
                      TpStatusBadge(
                        label: l10n.resource.managerSpaceBeta,
                        tone: TpStatusBadgeTone.neutral,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    l10n.resource.managerSpaceNotScanned,
                    style: styles.xs.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _confirmKillAll(
  BuildContext context,
  ResourceManagerCubit cubit,
) async {
  final l10n = context.l10n;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      return TpDialog(
        maxWidth: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpDialogHeader(
              title: l10n.resource.managerKillAllConfirmTitle,
              onClose: () => Navigator.of(ctx).pop(false),
            ),
            const SizedBox(height: 12),
            Text(l10n.resource.managerKillAllConfirmBody),
            TpDialogActions(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: Text(l10n.resource.managerKillAll),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
  if (confirmed == true) {
    await cubit.killAll();
  }
}
