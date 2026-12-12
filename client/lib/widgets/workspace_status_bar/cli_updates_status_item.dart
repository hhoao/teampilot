import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../cubits/cli_update_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/cli_update_entry.dart';
import '../../services/cli/cli_display_name.dart';
import '../../services/cli/cli_version_display.dart';
import '../cli/agent_catalog_scope.dart';
import '../cli/cli_brand_icon.dart';
import 'workspace_status_bar.dart';

/// Status-bar pill + popover for available CLI updates (`cli-updates`).
class CliUpdatesStatusItem implements WorkspaceStatusBarItem {
  CliUpdatesStatusItem({
    required this.onRefresh,
    required this.onUpdate,
    required this.onUpdateAll,
  });

  final Future<void> Function() onRefresh;
  final Future<void> Function(AgentId cli) onUpdate;
  final Future<void> Function() onUpdateAll;

  @override
  String get id => 'cli-updates';

  @override
  Widget buildSegment(BuildContext context, {required bool compact}) {
    return _CliUpdatesStatusSegment(
      compact: compact,
      onRefresh: onRefresh,
      onUpdate: onUpdate,
      onUpdateAll: onUpdateAll,
    );
  }
}

class _CliUpdatesStatusSegment extends StatefulWidget {
  const _CliUpdatesStatusSegment({
    required this.compact,
    required this.onRefresh,
    required this.onUpdate,
    required this.onUpdateAll,
  });

  final bool compact;
  final Future<void> Function() onRefresh;
  final Future<void> Function(AgentId cli) onUpdate;
  final Future<void> Function() onUpdateAll;

  @override
  State<_CliUpdatesStatusSegment> createState() =>
      _CliUpdatesStatusSegmentState();
}

class _CliUpdatesStatusSegmentState extends State<_CliUpdatesStatusSegment> {
  final _popover = TpPopoverController();

  @override
  void dispose() {
    _popover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CliUpdateCubit, CliUpdateState>(
      builder: (context, state) {
        final settled = state.phase == CliUpdatePhase.ready ||
            state.phase == CliUpdatePhase.failed;
        if (settled &&
            state.checkedCount == 0 &&
            state.phase != CliUpdatePhase.failed) {
          return const SizedBox.shrink();
        }
        final l10n = context.l10n;
        final cs = Theme.of(context).colorScheme;
        final styles = TpTextStyles.of(context);
        final count = state.entries.length;
        final active = count > 0;
        final label = count > 0
            ? (widget.compact
                ? '$count'
                : l10n.cli.updatePillCount(count: count))
            : (widget.compact ? '' : l10n.cli.updatePillNone);

        return TpActionMenuAnchor(
          controller: _popover,
          fixedPanelWidth: _CliUpdatesPanel.panelWidth,
          closeOnTapOutside: true,
          anchor: const TpAnchor(
            childAlignment: Alignment.bottomRight,
            overlayAlignment: Alignment.topRight,
            offset: Offset(0, -8),
          ),
          onOpen: () => unawaited(widget.onRefresh()),
          popoverBuilder: (context, menu) =>
              BlocBuilder<CliUpdateCubit, CliUpdateState>(
                builder: (context, state) => _CliUpdatesPanel(
                  state: state,
                  onRefresh: widget.onRefresh,
                  onUpdate: widget.onUpdate,
                  onUpdateAll: widget.onUpdateAll,
                ),
              ),
          child: Tooltip(
            message: l10n.cli.updatePillNone,
            child: TpHover(
              key: const Key('cli-updates-pill'),
              onTap: _popover.toggle,
              borderRadius: BorderRadius.circular(6),
              hoverColor: cs.onSurface.withValues(alpha: 0.07),
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 6 : 8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    Icons.system_update_rounded,
                    size: 13,
                    color: active ? cs.primary : cs.onSurfaceVariant,
                  ),
                  if (label.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: styles.xs.copyWith(
                        color: active ? cs.primary : cs.onSurfaceVariant,
                        height: 1.0,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CliUpdatesPanel extends StatelessWidget {
  const _CliUpdatesPanel({
    required this.state,
    required this.onRefresh,
    required this.onUpdate,
    required this.onUpdateAll,
  });

  static const double panelWidth = 380;
  static const double _listMaxHeight = 360;

  final CliUpdateState state;
  final Future<void> Function() onRefresh;
  final Future<void> Function(AgentId cli) onUpdate;
  final Future<void> Function() onUpdateAll;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final count = state.entries.length;
    final anyUpdating = state.updating.isNotEmpty;

    return SizedBox(
      key: const Key('cli-updates-panel'),
      width: panelWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  count > 0
                      ? l10n.cli.updatePanelTitle(count: count)
                      : (state.phase == CliUpdatePhase.ready
                            ? l10n.cli.updatePanelEmpty
                            : l10n.cli.updatePillNone),
                  style: styles.xs.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                    height: 1.0,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TpButton(
                key: const Key('cli-update-all'),
                variant: TpButtonVariant.secondary,
                size: TpControlSize.small,
                onPressed:
                    count > 0 && !anyUpdating ? onUpdateAll : null,
                child: Text(l10n.cli.updateAll),
              ),
              const SizedBox(width: 2),
              TpIconButton(
                key: const Key('cli-updates-refresh'),
                icon: Icons.refresh_rounded,
                tooltip: l10n.cli.updateRefresh,
                size: TpIconButton.kCompactSize,
                compact: true,
                onTap: () => unawaited(onRefresh()),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (count == 0)
            if (state.phase == CliUpdatePhase.checking)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Center(
                  child: Text(
                    l10n.cli.updateChecking,
                    style: styles.smColored(cs.onSurfaceVariant),
                  ),
                ),
              )
            else if (state.phase == CliUpdatePhase.ready)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle_outline_rounded,
                        size: 20,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n.cli.updatePanelEmpty,
                        style: styles.smColored(cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              )
            else
              // A failed check shows only the error banner below.
              const SizedBox.shrink()
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: _listMaxHeight),
              child: ListView.separated(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: count,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.25),
                ),
                itemBuilder: (context, index) {
                  final entry = state.entries[index];
                  return _CliUpdateRow(
                    entry: entry,
                    updating: state.isUpdating(entry.cli),
                    onUpdate: onUpdate,
                  );
                },
              ),
            ),
          if (state.phase == CliUpdatePhase.failed) ...[
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.25)),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                l10n.cli.updateFailed,
                style: styles.xs.copyWith(color: cs.error),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CliUpdateRow extends StatelessWidget {
  const _CliUpdateRow({
    required this.entry,
    required this.updating,
    required this.onUpdate,
  });

  final CliUpdateEntry entry;
  final bool updating;
  final Future<void> Function(AgentId cli) onUpdate;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final registry = AgentCatalogScope.of(context);
    final name = cliDisplayName(entry.cli, l10n, registry: registry);
    final installed = displayCliVersion(
      entry.installed,
      l10n.cli.readinessVersionUnknown,
    );
    final latest = displayCliVersion(
      entry.latest,
      l10n.cli.readinessVersionUnknown,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(
        children: [
          CliBrandIcon(
            cli: entry.cli,
            label: name,
            size: 26,
            borderRadius: 6,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: styles.smMediumColored(cs.onSurface),
                ),
                const SizedBox(height: 2),
                Text(
                  '$installed → $latest',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: styles.xs.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (updating)
            Text(
              l10n.cli.updateInstalling,
              style: styles.xs.copyWith(color: cs.onSurfaceVariant),
            )
          else
            TpButton(
              key: Key('cli-update-${entry.cli.value}'),
              variant: TpButtonVariant.secondary,
              size: TpControlSize.small,
              onPressed: () => unawaited(onUpdate(entry.cli)),
              child: Text(l10n.cli.updateSingle),
            ),
        ],
      ),
    );
  }
}
