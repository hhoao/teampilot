import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';

import '../../../../cubits/cli_presets_cubit.dart';
import '../../../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../../services/cli/cli_display_name.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'cli_preset_edit_dialog.dart';
import 'cli_preset_provider_navigation.dart';

class CliPresetsManageDialog extends StatelessWidget {
  const CliPresetsManageDialog({this.lockCli, super.key});

  /// When non-null, passed through to [CliPresetEditDialog] to lock the CLI
  /// dropdown. Used in native mode to restrict presets to the team CLI.
  final AgentId? lockCli;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = context.watch<CliPresetsCubit>().state;
    final presets = state.presets;

    return TpDialog(
      maxWidth: 640,
      scrollable: true,
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.workspace.cliPresetsManageTitle),
          const SizedBox(height: 16),
          if (presets.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                l10n.workspace.cliPresetsEmptyHint,
                textAlign: TextAlign.center,
                style: TpTextStyles.of(context).md,
              ),
            )
          else
            ...presets.map((preset) => _PresetRow(preset: preset)),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () => _openAddDialog(context),
            icon: const Icon(Icons.add),
            label: Text(l10n.workspace.cliAddPresetTitle),
          ),
          TpDialogActions(
            children: [
              TextButton(
                onPressed: () => _openProviders(context),
                child: Text(l10n.workspace.cliProviderConfig),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.cancel),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openProviders(BuildContext context) {
    openCliPresetProviderConfig(context, cli: lockCli ?? kDefaultAgentId);
  }

  void _openAddDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => CliPresetEditDialog(lockCli: lockCli),
    );
  }

  void _openEditDialog(BuildContext context, CliPreset preset) {
    showDialog<void>(
      context: context,
      builder: (_) => CliPresetEditDialog(existing: preset, lockCli: lockCli),
    );
  }

  Future<void> _deletePreset(BuildContext context, CliPreset preset) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.workspace.cliDeletePresetTitle),
        content: Text(l10n.workspace.cliDeletePresetConfirm(name: preset.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.delete.delete),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await context.read<CliPresetsCubit>().deletePreset(preset.id);
    }
  }
}

class _PresetRow extends StatelessWidget {
  const _PresetRow({required this.preset});

  final CliPreset preset;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final registry = AgentCatalogScope.of(context);
    final def = registry.tryGet(preset.cli);
    final cliName = def != null
        ? cliDisplayName(def.id, l10n, registry: registry)
        : preset.cli.value;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final subtitle = _subtitle(preset);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TpEllipsisText(
                  preset.name,
                  style: styles.lgColored(cs.onSurface),
                ),
                const SizedBox(height: 2),
                TpEllipsisText(
                  '$cliName · $subtitle',
                  style: styles.smColored(cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 20),
            tooltip: l10n.edit.edit,
            onPressed: () {
              final dialog = context
                  .findAncestorWidgetOfExactType<CliPresetsManageDialog>();
              if (dialog != null) {
                dialog._openEditDialog(context, preset);
              }
            },
          ),
          IconButton(
            icon: Icon(Icons.delete_outlined, size: 20, color: cs.error),
            tooltip: l10n.delete.delete,
            onPressed: () {
              final dialog = context
                  .findAncestorWidgetOfExactType<CliPresetsManageDialog>();
              if (dialog != null) {
                dialog._deletePreset(context, preset);
              }
            },
          ),
        ],
      ),
    );
  }

  String _subtitle(CliPreset preset) {
    final parts = <String>[];
    if (preset.provider.isNotEmpty) parts.add(preset.provider);
    if (preset.model.isNotEmpty) parts.add(preset.model);
    if (preset.effort.isNotEmpty) parts.add(preset.effort);
    return parts.isNotEmpty ? parts.join(' · ') : 'Not configured';
  }
}
