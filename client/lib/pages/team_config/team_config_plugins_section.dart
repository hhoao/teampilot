import 'package:teampilot/models/agent_identity.dart';
import 'package:flutter/material.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../cubits/plugin_cubit.dart';
import '../../cubits/launch_profile_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/plugin.dart';
import '../../models/team_config.dart';
import '../../services/cli/registry/cli_tool_registry_scope.dart';
import '../../utils/github/github_source_url.dart';
import '../../widgets/github_details_button.dart';
import 'team_config_cards.dart';
import '../../theme/workspace_surface_layers.dart';

class TeamPluginsSection extends StatelessWidget {
  const TeamPluginsSection({
    super.key,
    required this.team,
    required this.cubit,
    this.onManageGlobal,
  });

  final TeamProfile team;
  final LaunchProfileCubit cubit;

  /// Opens global plugin management. When null, falls back to the v1
  /// `/plugins` routes so this section stays usable outside the v2 workspace.
  final VoidCallback? onManageGlobal;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final onManage = onManageGlobal ?? () => context.go('/plugins');
    final cs = Theme.of(context).colorScheme;
    final textBase = cs.onSurface;
    final pluginState = context.watch<PluginCubit>().state;
    final teamState = context.watch<LaunchProfileCubit>().state;
    final syncing = teamState.isSyncingPlugins;
    final installed = pluginState.installed;
    final installedIds = installed.map((p) => p.id).toSet();
    final missingIds = team.pluginIds
        .where((id) => !installedIds.contains(id))
        .toList(growable: false);
    final assignedCount = installed
        .where((p) => team.pluginIds.contains(p.id))
        .length;
    final teamToolDef = CliToolRegistryScope.maybeOf(
      context,
    )?.tryGet(legacyCliOf(team.cli));
    final codexUnsupported = teamToolDef?.isLaunchSupported == false;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (codexUnsupported)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TeamConfigCard(
                child: Text(
                  l10n.team.pluginsCliUnsupportedBanner,
                  style: TpTextStyles.of(
                    context,
                  ).mdColored(textBase.withValues(alpha: 0.6)),
                ),
              ),
            ),
          TeamConfigCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TeamConfigCardHeader(
                  title: l10n.team.pluginsAssignedCount(
                    assigned: assignedCount,
                    total: installed.length,
                  ),
                  trailing: OutlinedButton.icon(
                    onPressed: onManage,
                    icon: Icon(
                      Icons.widgets_outlined,
                      size: context.tpIconSizes.md,
                    ),
                    label: Text(l10n.team.pluginsManage),
                  ),
                ),
                if (syncing) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
                if (missingIds.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.errorContainer.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      l10n.team.pluginsMissing(count: missingIds.length),
                      style: TpTextStyles.of(
                        context,
                      ).smColored(textBase.withValues(alpha: 0.75)),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                if (installed.isEmpty && missingIds.isEmpty)
                  TpEmptyState(
                    icon: Icons.inventory_2_outlined,
                    title: l10n.team.pluginsEmpty,
                    hint: l10n.team.pluginsEmptyHint,
                    actionLabel: l10n.team.pluginsGoDiscovery,
                    onAction:
                        onManageGlobal ??
                        () => context.go('/plugins/discovery'),
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final plugin in installed)
                        TeamPluginRow(
                          plugin: plugin,
                          assigned: team.pluginIds.contains(plugin.id),
                          onAssignedChanged: (assigned) {
                            final ids = List<String>.from(team.pluginIds);
                            if (assigned) {
                              if (!ids.contains(plugin.id)) ids.add(plugin.id);
                            } else {
                              ids.remove(plugin.id);
                            }
                            cubit.updateSelected(team.copyWith(pluginIds: ids));
                          },
                        ),
                      for (final id in missingIds)
                        TeamMissingPluginRow(
                          pluginId: id,
                          onRemove: () {
                            final ids = List<String>.from(team.pluginIds)
                              ..remove(id);
                            cubit.updateSelected(team.copyWith(pluginIds: ids));
                          },
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class TeamPluginRow extends StatelessWidget {
  const TeamPluginRow({
    super.key,
    required this.plugin,
    required this.assigned,
    required this.onAssignedChanged,
  });

  final Plugin plugin;
  final bool assigned;
  final ValueChanged<bool> onAssignedChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final textBase = cs.onSurface;
    final sourceLabel =
        plugin.marketplaceOwner != null && plugin.marketplaceName != null
        ? '${plugin.marketplaceOwner}/${plugin.marketplaceName}'
        : 'local';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: workspaceInsetDecoration(cs, radius: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          plugin.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TpTextStyles.of(
                            context,
                          ).mdBoldColored(textBase),
                        ),
                      ),
                      if (plugin.version.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          'v${plugin.version}',
                          style: TpTextStyles.of(
                            context,
                          ).xsSemiboldColored(textBase.withValues(alpha: 0.55)),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Text(
                        sourceLabel,
                        style: TpTextStyles.of(
                          context,
                        ).xsColored(textBase.withValues(alpha: 0.5)),
                      ),
                    ],
                  ),
                  if (plugin.description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      plugin.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TpTextStyles.of(
                        context,
                      ).smColored(textBase.withValues(alpha: 0.6)),
                    ),
                  ],
                ],
              ),
            ),
            GithubDetailsButton(
              url: plugin.githubBrowseUrl,
              label: l10n.plugins.cardDetails,
            ),
            const SizedBox(width: 8),
            Switch(value: assigned, onChanged: onAssignedChanged),
          ],
        ),
      ),
    );
  }
}

class TeamMissingPluginRow extends StatelessWidget {
  const TeamMissingPluginRow({
    super.key,
    required this.pluginId,
    required this.onRemove,
  });

  final String pluginId;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final textBase = cs.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: workspaceInsetDecoration(
          cs,
          radius: 10,
        ).copyWith(color: cs.surfaceContainerHighest.withValues(alpha: 0.35)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pluginId,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TpTextStyles.of(
                      context,
                    ).mdSemiboldColored(textBase.withValues(alpha: 0.55)),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.team.pluginsMissingLabel,
                    style: TpTextStyles.of(
                      context,
                    ).xsColored(cs.error.withValues(alpha: 0.85)),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onRemove,
              child: Text(l10n.team.pluginsRemoveMissing),
            ),
          ],
        ),
      ),
    );
  }
}
