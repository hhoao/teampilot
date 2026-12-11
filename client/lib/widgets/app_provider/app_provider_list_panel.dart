import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../cubits/app_provider_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../theme/workspace_surface_layers.dart';
import '../../utils/ui/app_keys.dart';
import '../../services/cli/cli_display_name.dart';
import 'brand_dropdown_rows.dart';
import 'provider_brand_icon.dart';
import 'provider_cli_install_gate.dart';

class AppProviderListPanel extends StatefulWidget {
  const AppProviderListPanel({
    this.selectedId,
    required this.onSelect,
    required this.onAdd,
    required this.onImport,
    required this.onEdit,
    required this.onDelete,
    this.hubStyle = false,
    super.key,
  });

  /// When omitted, selection is read from [AppProviderCubit].
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final VoidCallback onAdd;
  final Future<void> Function() onImport;
  final ValueChanged<AppProviderConfig> onEdit;
  final ValueChanged<String> onDelete;
  final bool hubStyle;

  @override
  State<AppProviderListPanel> createState() => _AppProviderListPanelState();
}

class _ProviderListHeaderState {
  const _ProviderListHeaderState({
    required this.isLoading,
    required this.selectedCli,
  });

  final bool isLoading;
  final AgentId selectedCli;

  @override
  bool operator ==(Object other) {
    return other is _ProviderListHeaderState &&
        other.isLoading == isLoading &&
        other.selectedCli == selectedCli;
  }

  @override
  int get hashCode => Object.hash(isLoading, selectedCli);
}

class _AppProviderListPanelState extends State<AppProviderListPanel> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<AppProviderConfig> _filterProviders(List<AppProviderConfig> providers) {
    if (_query.isEmpty) return providers;
    final q = _query.toLowerCase();
    return providers
        .where(
          (p) =>
              p.name.toLowerCase().contains(q) ||
              p.id.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final headerBg = widget.hubStyle ? cs.workspacePage : cs.workspaceCard;

    return Material(
      key: AppKeys.llmProviderList,
      color: widget.hubStyle ? Colors.transparent : cs.workspaceCard,
      shape: widget.hubStyle
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: cs.outlineVariant),
            ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: headerBg,
              border: Border(
                bottom: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
            child:
                BlocSelector<
                  AppProviderCubit,
                  AppProviderState,
                  _ProviderListHeaderState
                >(
                  selector: (state) => _ProviderListHeaderState(
                    isLoading: state.isLoading,
                    selectedCli: state.selectedCli,
                  ),
                  builder: (context, header) {
                    final cubit = context.read<AppProviderCubit>();
                    return _ProviderListControls(
                      search: _search,
                      onQueryChanged: (value) => setState(() => _query = value),
                      onAdd: widget.onAdd,
                      onImport: widget.onImport,
                      isLoading: header.isLoading,
                      selectedCli: header.selectedCli,
                      onCliChanged: cubit.setSelectedCli,
                    );
                  },
                ),
          ),
          Expanded(
            child:
                BlocSelector<
                  AppProviderCubit,
                  AppProviderState,
                  ({List<AppProviderConfig> providers, AgentId cli})
                >(
                  selector: (state) => (
                    providers: state.providers,
                    cli: state.selectedCli,
                  ),
                  builder: (context, scope) {
                    final providers = _filterProviders(scope.providers);
                    if (providers.isEmpty) {
                      return ProviderCliInstallGate(
                        cli: scope.cli,
                        gateWhen: widget.hubStyle,
                        child: Center(child: Text(l10n.selectProvider)),
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                      itemCount: providers.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final provider = providers[index];
                        return _ProviderListTileHost(
                          key: ValueKey(provider.id),
                          provider: provider,
                          hubStyle: widget.hubStyle,
                          selectedIdOverride: widget.selectedId,
                          onTap: () => widget.onSelect(provider.id),
                          onEdit: () => widget.onEdit(provider),
                          onDelete: () => widget.onDelete(provider.id),
                        );
                      },
                    );
                  },
                ),
          ),
        ],
      ),
    );
  }
}

class _ProviderListTileHost extends StatelessWidget {
  const _ProviderListTileHost({
    required this.provider,
    required this.hubStyle,
    required this.selectedIdOverride,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
    super.key,
  });

  final AppProviderConfig provider;
  final bool hubStyle;
  final String? selectedIdOverride;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    if (hubStyle) {
      return RepaintBoundary(
        child: _ProviderListTile(
          provider: provider,
          selected: false,
          hubStyle: hubStyle,
          onTap: onTap,
          onEdit: onEdit,
          onDelete: onDelete,
        ),
      );
    }

    if (selectedIdOverride != null) {
      return RepaintBoundary(
        child: _ProviderListTile(
          provider: provider,
          selected: provider.id == selectedIdOverride,
          hubStyle: hubStyle,
          onTap: onTap,
          onEdit: onEdit,
          onDelete: onDelete,
        ),
      );
    }

    return BlocSelector<AppProviderCubit, AppProviderState, bool>(
      selector: (state) => state.selectedId == provider.id,
      builder: (context, selected) {
        return RepaintBoundary(
          child: _ProviderListTile(
            provider: provider,
            selected: selected,
            hubStyle: hubStyle,
            onTap: onTap,
            onEdit: onEdit,
            onDelete: onDelete,
          ),
        );
      },
    );
  }
}

class _ProviderListControls extends StatelessWidget {
  const _ProviderListControls({
    required this.search,
    required this.onQueryChanged,
    required this.onAdd,
    required this.onImport,
    required this.isLoading,
    required this.selectedCli,
    required this.onCliChanged,
  });

  final TextEditingController search;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onAdd;
  final Future<void> Function() onImport;
  final bool isLoading;
  final AgentId selectedCli;
  final ValueChanged<AgentId> onCliChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final registry = AgentCatalogScope.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 0),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Narrow split panes can shrink below the add control; avoid
              // RenderFlex overflow instead of forcing a 32px button into ~7px.
              if (constraints.maxWidth < 36) {
                return const SizedBox(height: 32);
              }
              final showTitle = constraints.maxWidth >= 72;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (showTitle)
                    Expanded(
                      child: Text(
                        l10n.provider.list,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: styles.mdSemiboldTightSnug,
                      ),
                    )
                  else
                    const Spacer(),
                  TpActionMenuButton(
                    tooltip: l10n.add,
                    icon: Icon(Icons.add),
                    size: 32,
                    specs: [
                      TpActionMenuSpec.item(
                        value: 'add',
                        icon: Icons.add,
                        label: l10n.addProvider,
                      ),
                      TpActionMenuSpec.item(
                        value: 'import',
                        icon: Icons.upload_file_outlined,
                        label: l10n.appProvider.import,
                        enabled: !isLoading,
                      ),
                    ],
                    onSelected: (action) {
                      switch (action) {
                        case 'add':
                          onAdd();
                        case 'import':
                          onImport();
                      }
                    },
                  ),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TpSelect<AgentId>(
            items: registry.all.map((definition) => definition.id).toList(),
            initialItem: selectedCli,
            itemLabel: (cli) {
              final def = registry.tryGet(cli);
              return def == null
                  ? cli.value
                  : cliDisplayName(def.id, l10n, registry: registry);
            },
            itemBuilder: (context, cli) => cliDropdownRow(
              context,
              cli: cli,
              label: cliDisplayName(cli, l10n, registry: registry),
              registry: registry,
            ),
            onChanged: (cli) {
              if (cli != null) onCliChanged(cli);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: TextField(
            controller: search,
            decoration: tpSearchPillDecoration(
              context,
              hintText: l10n.filterProviders,
            ),
            onChanged: (v) => onQueryChanged(v.trim()),
          ),
        ),
      ],
    );
  }
}

class _ProviderListTile extends StatelessWidget {
  const _ProviderListTile({
    required this.provider,
    required this.selected,
    required this.hubStyle,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final AppProviderConfig provider;
  final bool selected;
  final bool hubStyle;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final registry = AgentCatalogScope.of(context);
    final hasModelCount =
        registry.capability<ProviderCapability>(provider.cli)?.showModelCount ==
        true;
    final subtitle = hasModelCount
        ? l10n.provider.listModelCount(count: providerModelCount(provider))
        : cliDisplayName(provider.cli, l10n, registry: registry);
    final titleColor = selected ? cs.onPrimaryContainer : cs.onSurface;
    final subtitleColor = selected
        ? cs.onPrimaryContainer.withValues(alpha: 0.74)
        : cs.onSurfaceVariant;
    final tileColor = selected
        ? cs.primaryContainer
        : hubStyle
        ? cs.workspaceSubtleSurface
        : cs.workspaceInset;
    final titleStyle = selected
        ? styles.mdSemiboldColored(titleColor)
        : styles.mdMediumColored(titleColor);

    final radius = BorderRadius.circular(8);
    return Material(
      color: tileColor,
      borderRadius: radius,
      child: ListTile(
        selected: selected,
        shape: RoundedRectangleBorder(borderRadius: radius),
        iconColor: titleColor,
        textColor: titleColor,
        leading: ProviderBrandIcon.fromConfig(
          provider,
          size: 32,
          borderRadius: 8,
        ),
        title: Text(
          provider.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: titleStyle,
        ),
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: styles.smColored(subtitleColor),
        ),
        trailing: hubStyle
            ? Icon(Icons.chevron_right, color: titleColor)
            : TpActionMenuButton(
                icon: Icon(Icons.more_horiz, color: titleColor),
                specs: [
                  TpActionMenuSpec.item(
                    value: 'edit',
                    icon: Icons.edit_outlined,
                    label: l10n.edit.edit,
                  ),
                  TpActionMenuSpec.item(
                    value: 'delete',
                    icon: Icons.delete_outline,
                    label: l10n.delete.delete,
                    destructive: true,
                  ),
                ],
                onSelected: (action) {
                  switch (action) {
                    case 'edit':
                      onEdit();
                    case 'delete':
                      onDelete();
                  }
                },
              ),
        onTap: onTap,
        onLongPress: onEdit,
      ),
    );
  }
}
