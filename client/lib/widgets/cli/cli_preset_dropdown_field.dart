import 'package:teampilot/models/agent_identity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubits/cli_presets_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/cli_preset.dart';
import '../../models/team_config.dart';
import '../../services/cli/preset_resolver.dart';
import '../../services/cli/registry/cli_tool_registry_scope.dart';
import 'package:shared_ui/shared_ui.dart';
import 'cli_brand_icon.dart';

/// Dropdown for choosing a global CLI preset (provider/model/CLI bundle).
class CliPresetDropdownField extends StatelessWidget {
  const CliPresetDropdownField({
    required this.selectedPresetId,
    required this.onChanged,
    this.label,
    this.cliFilter,
    this.emptyHint,
    super.key,
  });

  final String? selectedPresetId;
  final ValueChanged<String?> onChanged;
  final String? label;

  /// When set, only presets for this CLI are offered (bound-session scoping).
  final CliTool? cliFilter;

  /// Shown instead of the generic empty hint when [cliFilter] matches nothing.
  final String? emptyHint;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final presetsState = context.watch<CliPresetsCubit>().state;

    if (presetsState.status == CliPresetsLoadStatus.loading) {
      return const LinearProgressIndicator(minHeight: 2);
    }

    final allPresets = presetsState.presets;
    final presets = cliFilter == null
        ? allPresets
        : presetsForCli(allPresets, cliFilter!);
    if (presets.isEmpty) {
      return Text(
        cliFilter != null && emptyHint != null
            ? emptyHint!
            : l10n.workspace.cliPresetsEmptyHint,
        style: TpTextStyles.of(context).sm,
      );
    }

    final initialId = _resolveInitialId(presets, selectedPresetId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label != null) ...[
          Text(label!, style: TpTextStyles.of(context).smSemibold),
          const SizedBox(height: 8),
        ],
        TpSelect<String>(
          key: ValueKey('cli-preset-dropdown-$initialId'),
          items: presets.map((p) => p.id).toList(growable: false),
          initialItem: initialId,
          decoration: TpSelectDecorations.themed(context),
          onChanged: onChanged,
          itemLabel: (presetId) =>
              presetsState.presetById(presetId)?.name ?? presetId,
          itemBuilder: (context, presetId) {
            final preset = presetsState.presetById(presetId);
            if (preset == null) {
              return Text(presetId, style: TpTextStyles.of(context).sm);
            }
            return _CliPresetDropdownItem(preset: preset);
          },
        ),
      ],
    );
  }

  String _resolveInitialId(List<CliPreset> presets, String? selected) {
    final trimmed = selected?.trim() ?? '';
    if (trimmed.isNotEmpty && presets.any((p) => p.id == trimmed)) {
      return trimmed;
    }
    return presets.first.id;
  }
}

class _CliPresetDropdownItem extends StatelessWidget {
  const _CliPresetDropdownItem({required this.preset});

  final CliPreset preset;

  @override
  Widget build(BuildContext context) {
    final registry = CliToolRegistryScope.of(context);
    final def = registry.tryGet(legacyCliOf(preset.cli));
    final cs = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CliBrandIcon(
          cli: legacyCliOf(preset.cli),
          definition: def,
          size: 22,
          borderRadius: 6,
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            preset.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TpTextStyles.of(context).lgColored(cs.onSurface),
          ),
        ),
      ],
    );
  }
}
