import 'package:teampilot/models/agent_identity.dart';
import 'package:flutter/material.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/app_provider_config.dart';
import '../../models/cli_preset.dart';
import '../../models/team_config.dart';
import '../../pages/team_config/team_config_helpers.dart';
import '../../services/cli/preset_resolver.dart';
import '../../services/cli/registry/cli_display_name.dart';
import '../../services/cli/registry/cli_tool_registry.dart';
import 'package:shared_ui/shared_ui.dart';
import 'cli_launch_config_dropdown.dart';
import 'member_launch_config_kind.dart';
import 'preset_launch_picker_field.dart';

/// Configuration type row: inherit team / preset / custom.
class MemberLaunchConfigTypeField extends StatelessWidget {
  const MemberLaunchConfigTypeField({
    required this.currentKind,
    required this.onChanged,
    this.decoration,
    this.showDividerBelow = false,
    super.key,
  });

  final MemberLaunchConfigKind currentKind;
  final ValueChanged<MemberLaunchConfigKind> onChanged;
  final TpSelectDecoration? decoration;
  final bool showDividerBelow;

  static const _items = MemberLaunchConfigKind.values;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dropdownDeco = decoration ?? TpSelectDecorations.themed(context);

    return TpPreferenceRow(
      title: l10n.member.launchConfigTypeLabel,
      trailing: cliLaunchConfigDropdown(
        TpSelect<MemberLaunchConfigKind>(
          items: _items,
          initialItem: currentKind,
          hintText: l10n.member.launchConfigTypeLabel,
          decoration: dropdownDeco,
          itemLabel: (kind) => _kindLabel(l10n, kind),
          onChanged: (value) {
            if (value == null) return;
            onChanged(value);
          },
        ),
      ),
      showDividerBelow: showDividerBelow,
    );
  }

  static String _kindLabel(AppLocalizations l10n, MemberLaunchConfigKind kind) {
    return switch (kind) {
      MemberLaunchConfigKind.inheritTeam => l10n.member.presetInheritTeam,
      MemberLaunchConfigKind.preset => l10n.member.launchConfigTypePreset,
      MemberLaunchConfigKind.custom => l10n.member.presetCustom,
    };
  }
}

/// Read-only summary of what the team default resolves to when inheriting.
class MemberLaunchInheritSummary extends StatelessWidget {
  const MemberLaunchInheritSummary({
    required this.team,
    required this.presets,
    required this.registry,
    required this.providerState,
    super.key,
  });

  final TeamProfile team;
  final List<CliPreset> presets;
  final CliToolRegistry registry;
  final AppProviderState providerState;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final bundle = resolveTeamLaunchBundle(team: team, globalPresets: presets);
    final subtitle = bundle.isConfigured
        ? _bundleSummary(
            l10n: l10n,
            registry: registry,
            bundle: bundle,
            providerState: providerState,
          )
        : l10n.member.launchConfigInheritUnset;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: styles.smMediumColored(
              bundle.isConfigured ? cs.onSurface : cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  static String _bundleSummary({
    required AppLocalizations l10n,
    required CliToolRegistry registry,
    required TeamLaunchBundle bundle,
    required AppProviderState providerState,
  }) {
    if (bundle.sourcePreset != null) {
      final preset = bundle.sourcePreset!;
      final provider = providerConfigForPreset(
        providers: providerState.providersFor(legacyCliOf(preset.cli)),
        preset: preset,
      );
      return presetPickerSubtitle(
        registry: registry,
        l10n: l10n,
        preset: preset,
        provider: provider,
      );
    }

    final def = registry.tryGet(legacyCliOf(bundle.cli));
    final cliName = def != null ? cliDisplayName(def, l10n) : bundle.cli.value;
    AppProviderConfig? provider;
    for (final p in providerState.providersFor(legacyCliOf(bundle.cli))) {
      if (p.id == bundle.provider.trim()) {
        provider = p;
        break;
      }
    }
    final providerName = provider?.name.trim().isNotEmpty == true
        ? provider!.name.trim()
        : bundle.provider.trim();
    final parts = <String>[
      if (providerName.isNotEmpty) providerName,
      if (bundle.model.trim().isNotEmpty) bundle.model.trim(),
      if (bundle.effort.trim().isNotEmpty) bundle.effort.trim(),
    ];
    if (parts.isEmpty) return cliName;
    return '$cliName · ${parts.join(' · ')}';
  }
}

/// Preset picker shown when configuration type is [MemberLaunchConfigKind.preset].
class MemberLaunchPresetField extends StatelessWidget {
  const MemberLaunchPresetField({
    required this.items,
    required this.currentToken,
    required this.eligiblePresets,
    required this.registry,
    required this.providerState,
    required this.onChanged,
    this.decoration,
    super.key,
  });

  final List<String> items;
  final String currentToken;
  final List<CliPreset> eligiblePresets;
  final CliToolRegistry registry;
  final AppProviderState providerState;
  final ValueChanged<String> onChanged;
  final TpSelectDecoration? decoration;

  @override
  Widget build(BuildContext context) {
    return PresetLaunchPickerField(
      mode: PresetLaunchPickerMode.presetOnly,
      items: items,
      currentToken: currentToken,
      eligiblePresets: eligiblePresets,
      registry: registry,
      providerState: providerState,
      decoration: decoration,
      onChanged: onChanged,
    );
  }
}

String memberLaunchPresetToken(TeamMemberConfig member) {
  if (member.hasExplicitPreset) return member.activePresetId!;
  return '';
}
