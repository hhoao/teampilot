import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../services/cli/cli_display_name.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../../pages/home_workspace/workspace/config/workspace_cli_config_helpers.dart';
import '../../pages/home_workspace/workspace/config/workspace_cli_effort_helpers.dart';
import '../../pages/team_config/team_config_helpers.dart';
import '../../widgets/app_provider/brand_dropdown_rows.dart';
import '../../widgets/app_provider/cli_effort_picker_field.dart';
import '../../widgets/app_provider/provider_model_picker_field.dart';
import 'cli_launch_config_dropdown.dart';

/// How the effort picker resolves visibility and labels.
enum CliLaunchEffortContext { team, member, standalone }

/// CLI row variants for launch configure dialogs.
enum CliLaunchCliFieldKind { hidden, toolList, mixedTeam, mixedMember }

/// Provider / model / effort fields shared by launch configure dialogs.
class CliLaunchCustomFields extends StatelessWidget {
  const CliLaunchCustomFields({
    required this.catalogCli,
    required this.providers,
    required this.providerId,
    required this.modelId,
    required this.effortId,
    required this.registry,
    required this.onProviderChanged,
    required this.onModelChanged,
    required this.onEffortChanged,
    this.cliFieldKind = CliLaunchCliFieldKind.hidden,
    this.cliItems = const [],
    this.mixedMemberCliItems = const [],
    this.cliToken,
    this.onCliChanged,
    this.onMixedCliTokenChanged,
    this.cliSubtitle,
    this.team,
    this.member,
    this.effortContext = CliLaunchEffortContext.standalone,
    this.effortSubtitle,
    this.effortAllowInherit = false,
    this.effortInheritLabel,
    this.providerTitle,
    this.modelTitle,
    this.effortTitle,
    this.dropdownKeyPrefix = 'cli-launch',
    this.decoration,
    this.providerHasError = false,
    super.key,
  });

  final AgentId catalogCli;
  final List<AppProviderConfig> providers;
  final String providerId;
  final String modelId;
  final String effortId;
  final AgentCapabilityCatalog registry;
  final ValueChanged<String> onProviderChanged;
  final ValueChanged<String> onModelChanged;
  final ValueChanged<String> onEffortChanged;
  final CliLaunchCliFieldKind cliFieldKind;
  final List<AgentId> cliItems;
  final List<String> mixedMemberCliItems;
  final String? cliToken;
  final ValueChanged<AgentId>? onCliChanged;
  final ValueChanged<String>? onMixedCliTokenChanged;
  final String? cliSubtitle;
  final TeamProfile? team;
  final TeamMemberConfig? member;
  final CliLaunchEffortContext effortContext;
  final String? effortSubtitle;
  final bool effortAllowInherit;
  final String? effortInheritLabel;
  final String? providerTitle;
  final String? modelTitle;
  final String? effortTitle;
  final String dropdownKeyPrefix;
  final TpSelectDecoration? decoration;

  /// Paints the provider select trigger red (validation feedback from the
  /// enclosing TpFormField).
  final bool providerHasError;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dropdownDeco = decoration ?? TpSelectDecorations.themed(context);
    final providerIds = providers.map((p) => p.id).toList()..sort();
    if (providerId.isNotEmpty && !providerIds.contains(providerId)) {
      providerIds.add(providerId);
    }
    final providerLabels = {
      for (final provider in providers) provider.id: provider.name,
      if (providerId.isNotEmpty && !providers.any((p) => p.id == providerId))
        providerId: providerId,
    };
    final selectedProvider = _selectedProvider(providers, providerId);
    final hideModelPicker = workspaceCliHidesModelPicker(
      registry,
      catalogCli,
      selectedProvider,
    );
    final showEffortPicker = _showsEffortPicker(context, selectedProvider);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (cliFieldKind != CliLaunchCliFieldKind.hidden)
          _buildCliRow(context, l10n, dropdownDeco),
        if (providers.isEmpty)
          TpPreferenceRow(
            title: providerTitle ?? l10n.provider.provider,
            trailing: Text(
              l10n.onboarding.defaultPresetEmpty,
              style: TpTextStyles.of(context).mutedSm,
            ),
            showDividerBelow: false,
          )
        else ...[
          TpPreferenceRow(
            title: providerTitle ?? l10n.provider.provider,
            trailing: cliLaunchConfigDropdown(
              TpSelect<String>(
                key: ValueKey(
                  '$dropdownKeyPrefix-provider-$catalogCli-$providerId',
                ),
                items: providerIds,
                initialItem: providerId.isEmpty ? null : providerId,
                hintText: l10n.selectProvider,
                decoration: dropdownDeco,
                hasError: providerHasError,
                onChanged: (value) {
                  if (value == null || value.isEmpty) return;
                  onProviderChanged(value);
                },
                itemLabel: (value) => providerLabels[value] ?? value,
                itemBuilder: providerDropdownItemBuilder(
                  providers: providers,
                  labelFor: (value) => providerLabels[value] ?? value,
                ),
              ),
            ),
            showDividerBelow: !hideModelPicker || showEffortPicker,
          ),
          if (!hideModelPicker)
            TpPreferenceRow(
              title: modelTitle ?? l10n.model,
              trailing: cliLaunchConfigDropdown(
                ProviderModelPickerField(
                  key: ValueKey(
                    '$dropdownKeyPrefix-model-$providerId-$modelId',
                  ),
                  cli: catalogCli,
                  providerId: providerId,
                  provider: selectedProvider,
                  value: modelId,
                  hintText: l10n.selectModel,
                  decoration: dropdownDeco,
                  onChanged: onModelChanged,
                ),
              ),
              showDividerBelow: showEffortPicker,
            ),
          if (showEffortPicker)
            TpPreferenceRow(
              title: effortTitle ?? l10n.team.effortLevel,
              subtitle: effortSubtitle,
              trailing: cliLaunchConfigDropdown(
                CliEffortPickerField(
                  key: ValueKey(
                    '$dropdownKeyPrefix-effort-$providerId-$modelId-$effortId',
                  ),
                  cli: catalogCli,
                  value: effortId,
                  team: team,
                  member: member,
                  provider: selectedProvider,
                  model: modelId,
                  allowInherit: effortAllowInherit,
                  inheritLabel: effortInheritLabel,
                  decoration: dropdownDeco,
                  onChanged: onEffortChanged,
                ),
              ),
              showDividerBelow: false,
            ),
        ],
      ],
    );
  }

  Widget _buildCliRow(
    BuildContext context,
    AppLocalizations l10n,
    TpSelectDecoration dropdownDeco,
  ) {
    return switch (cliFieldKind) {
      CliLaunchCliFieldKind.toolList => TpPreferenceRow(
        title: l10n.ai.featureCliLabel,
        trailing: cliLaunchConfigDropdown(
          TpSelect<AgentId>(
            items: cliItems,
            initialItem: catalogCli,
            decoration: dropdownDeco,
            itemLabel: (cli) {
              final def = registry.tryGet(cli);
              return def == null
                  ? cli.value
                  : cliDisplayName(def.id, l10n, registry: registry);
            },
            onChanged: (cli) {
              if (cli == null || cli == catalogCli) return;
              onCliChanged?.call(cli);
            },
          ),
        ),
        showDividerBelow: providers.isNotEmpty,
      ),
      CliLaunchCliFieldKind.mixedTeam => TpPreferenceRow(
        title: l10n.team.cliLabel,
        subtitle: cliSubtitle,
        trailing: cliLaunchConfigDropdown(
          TpSelect<AgentId>(
            items: cliItems,
            initialItem: catalogCli,
            decoration: dropdownDeco,
            itemLabel: (cli) {
              final def = registry.tryGet(cli);
              return def == null
                  ? cli.value
                  : cliDisplayName(def.id, l10n, registry: registry);
            },
            onChanged: (value) {
              if (value == null || value == catalogCli) return;
              onCliChanged?.call(value);
            },
            itemBuilder: (ctx, cli) {
              final def = registry.tryGet(cli);
              return cliDropdownRow(
                ctx,
                cli: cli,
                label: def == null
                    ? cli.value
                    : cliDisplayName(def.id, l10n, registry: registry),
                registry: registry,
              );
            },
          ),
        ),
        showDividerBelow: true,
      ),
      CliLaunchCliFieldKind.mixedMember => TpPreferenceRow(
        title: l10n.team.cliLabel,
        trailing: cliLaunchConfigDropdown(
          TpSelect<String>(
            items: mixedMemberCliItems,
            initialItem: cliToken,
            decoration: dropdownDeco,
            itemLabel: (value) {
              final def = registry.tryGet(
                decodeRegisteredAgentId(registry, value),
              );
              return def == null
                  ? value
                  : cliDisplayName(def.id, l10n, registry: registry);
            },
            onChanged: (value) {
              if (value == null || value == cliToken) return;
              onMixedCliTokenChanged?.call(value);
            },
            itemBuilder: (ctx, value) {
              final cli = decodeRegisteredAgentId(registry, value);
              final def = registry.tryGet(cli);
              return cliDropdownRow(
                ctx,
                cli: cli,
                label: def == null
                    ? value
                    : cliDisplayName(def.id, l10n, registry: registry),
                registry: registry,
              );
            },
          ),
        ),
        showDividerBelow: true,
      ),
      CliLaunchCliFieldKind.hidden => const SizedBox.shrink(),
    };
  }

  bool _showsEffortPicker(BuildContext context, AppProviderConfig? provider) {
    return switch (effortContext) {
      CliLaunchEffortContext.team => teamShowsEffortPicker(
        context,
        cli: catalogCli,
        placement: EffortPickerPlacement.team,
        model: modelId,
      ),
      CliLaunchEffortContext.member => teamShowsEffortPicker(
        context,
        cli: catalogCli,
        placement: EffortPickerPlacement.member,
        model: modelId,
      ),
      CliLaunchEffortContext.standalone => workspaceCliShowsEffortPicker(
        registry: registry,
        cli: catalogCli,
        provider: provider,
        model: modelId,
      ),
    };
  }

  AppProviderConfig? _selectedProvider(
    Iterable<AppProviderConfig> providers,
    String id,
  ) {
    for (final provider in providers) {
      if (provider.id == id) return provider;
    }
    return null;
  }
}
