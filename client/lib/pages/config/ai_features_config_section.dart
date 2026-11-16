import 'package:teampilot_common/agent_id.dart';
import '../../models/team_config.dart';
import '../../models/agent_identity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import '../../widgets/settings/configured_status_badge.dart';

import '../../cubits/ai_feature_settings_cubit.dart';
import '../../cubits/app_provider_cubit.dart';
import '../../cubits/cli_presets_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/ai_feature_setting.dart';
import '../../models/app_provider_config.dart';
import '../../services/ai_generation/ai_feature_setting_resolver.dart';
import '../../services/cli/registry/capabilities/headless_capability.dart';
import '../../services/cli/registry/capabilities/provider_capability.dart';
import '../../services/cli/registry/cli_tool_registry.dart';
import '../../services/cli/registry/cli_tool_registry_scope.dart';
import '../../widgets/app_provider/provider_brand_icon.dart';
import '../../widgets/cli/cli_brand_icon.dart';
import '../../widgets/cli_launch_config/cli_launch_custom_fields.dart';
import '../../widgets/cli_launch_config/preset_launch_picker_field.dart';
import '../home_workspace/workspace/config/cli_presets_manage_dialog.dart';
import '../home_workspace/workspace/config/workspace_cli_config_helpers.dart';
import '../home_workspace/workspace/config/workspace_cli_effort_helpers.dart';
import '../../services/cli/registry/cli_display_name.dart';

/// Global "AI Features" settings: per-feature CLI/provider/model/effort.
class AiFeaturesConfigWorkspace extends StatelessWidget {
  const AiFeaturesConfigWorkspace({this.showHeading = true, super.key});

  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return BlocBuilder<AiFeatureSettingsCubit, AiFeatureSettingsState>(
      builder: (context, state) {
        return SingleChildScrollView(
          child: TpCard.outlined(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHeading) ...[
                  TpSectionHeader(title: l10n.ai.features),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                    child: Text(
                      l10n.ai.featuresPageSubtitle,
                      style: TpTextStyles.of(context).smMediumColored(
                        Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                AiFeatureConfigRow(
                  feature: AiFeatureId.commitMessage,
                  title: l10n.ai.featureCommitMessageTitle,
                  intro: l10n.ai.featureCommitMessageSubtitle,
                  icon: Icons.auto_awesome_outlined,
                  setting: state.settingFor(AiFeatureId.commitMessage),
                  showDividerBelow: true,
                ),
                AiFeatureConfigRow(
                  feature: AiFeatureId.teamGenerate,
                  title: l10n.ai.featureTeamGenerateTitle,
                  intro: l10n.ai.featureTeamGenerateSubtitle,
                  icon: Icons.groups_outlined,
                  setting: state.settingFor(AiFeatureId.teamGenerate),
                  showDividerBelow: false,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class AiFeatureConfigRow extends StatelessWidget {
  const AiFeatureConfigRow({
    required this.feature,
    required this.title,
    required this.intro,
    required this.icon,
    required this.setting,
    this.showDividerBelow = true,
    super.key,
  });

  final AiFeatureId feature;
  final String title;
  final String intro;
  final IconData icon;
  final AiFeatureSetting? setting;
  final bool showDividerBelow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final registry = CliToolRegistryScope.of(context);
    final appProviders = context.watch<AppProviderCubit>().state;
    final presets = context.watch<CliPresetsCubit>().state.presets;

    final resolved = resolveAiFeatureSetting(
      stored: setting,
      appProviders: appProviders,
      registry: registry,
      globalPresets: presets,
    );
    final cli = resolved.cli;
    final cliDef = registry.tryGet(cli);
    final providers = aiFeatureProvidersForCli(cli, appProviders, registry);
    final provider = providers
        .where((p) => p.id == resolved.providerId)
        .firstOrNull;
    final hidesModelPicker = workspaceCliHidesModelPicker(
      registry,
      legacyCliOf(cli),
      provider,
    );
    final configured = aiFeatureIsConfigured(
      stored: setting,
      registry: registry,
      appProviders: appProviders,
      globalPresets: presets,
    );
    final configLine = aiFeatureConfigLine(
      l10n: l10n,
      registry: registry,
      configured: configured,
      stored: setting,
      resolved: resolved,
      provider: provider,
      hidesModelPicker: hidesModelPicker,
      globalPresets: presets,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              configured && provider != null && provider.icon.isNotEmpty
                  ? ProviderBrandIcon.fromConfig(
                      provider,
                      size: 40,
                      borderRadius: 10,
                    )
                  : cliDef != null
                  ? CliBrandIcon(
                      cli: cliToolOf(cli) ?? kDefaultCli,
                      definition: cliDef,
                      label: cliDisplayName(cliDef, l10n),
                      size: 40,
                      borderRadius: 10,
                    )
                  : _FeatureIcon(icon: icon),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: styles.lgColored(cs.onSurface),
                          ),
                        ),
                        const SizedBox(width: 8),
                        configuredStatusBadge(context, configured: configured),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      intro,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: styles.smColored(cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      configLine,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: styles.smMediumColored(cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () => _openConfigureDialog(
                  context,
                  feature: feature,
                  title: title,
                  initial: setting ?? resolved,
                ),
                icon: Icon(Icons.tune, size: context.tpIconSizes.sm),
                label: Text(l10n.workspace.cliConfigure),
              ),
            ],
          ),
        ),
        if (showDividerBelow)
          Divider(
            height: 1,
            thickness: 1,
            color: cs.outlineVariant.withValues(alpha: 0.5),
          ),
      ],
    );
  }
}

class _FeatureIcon extends StatelessWidget {
  const _FeatureIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Icon(icon, size: 22, color: cs.onSurfaceVariant),
    );
  }
}

Future<void> _openConfigureDialog(
  BuildContext context, {
  required AiFeatureId feature,
  required String title,
  required AiFeatureSetting initial,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AiFeatureConfigureDialog(
      feature: feature,
      title: title,
      initial: initial,
    ),
  );
}

class AiFeatureConfigureDialog extends StatefulWidget {
  const AiFeatureConfigureDialog({
    required this.feature,
    required this.title,
    required this.initial,
    super.key,
  });

  final AiFeatureId feature;
  final String title;
  final AiFeatureSetting initial;

  @override
  State<AiFeatureConfigureDialog> createState() =>
      _AiFeatureConfigureDialogState();
}

class _AiFeatureConfigureDialogState extends State<AiFeatureConfigureDialog> {
  late String? _activePresetId;
  late AgentIdentityRef _cli;
  late String _providerId;
  late String _modelId;
  late String _effortId;

  List<AgentIdentityRef> _cliItems(CliToolRegistry registry) => [
    // Temporary gate: Antigravity's headless calls cannot provision provider
    // credentials into the isolated config dir yet, so offering it here would
    // produce unauthenticated runs. Remove once the headless provisioning
    // follow-up lands.
    for (final def in registry.launchable)
      if (registry.capability<HeadlessCredentialProvisioningPendingCapability>(
            def.id,
          ) ==
          null)
        def.id,
  ];

  @override
  void initState() {
    super.initState();
    _activePresetId = widget.initial.activePresetId;
    _cli = legacyCliOf(widget.initial.cli);
    _providerId = widget.initial.providerId;
    _modelId = widget.initial.model;
    _effortId = widget.initial.effort;
  }

  bool get _isPresetActive =>
      _activePresetId != null && _activePresetId!.isNotEmpty;

  void _applyPresetChoice(String token) {
    if (token == kPresetLaunchCustomOption) {
      setState(() => _activePresetId = null);
      return;
    }
    setState(() => _activePresetId = token);
  }

  Future<void> _save() async {
    await context.read<AiFeatureSettingsCubit>().updateSetting(
      widget.feature,
      AiFeatureSetting(
        activePresetId: _isPresetActive ? _activePresetId : null,
        cli: _cli.agentId,
        providerId: _providerId,
        model: _modelId,
        effort: _effortId,
      ),
    );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _applyCli(AgentIdentityRef nextCli) {
    final registry = CliToolRegistryScope.of(context);
    final appProviders = context.read<AppProviderCubit>().state;
    final nextProviders = aiFeatureProvidersForCli(
      nextCli.agentId,
      appProviders,
      registry,
    );
    final nextProviderId = _defaultProviderIdForCli(
      nextCli,
      nextProviders,
      appProviders,
    );
    final nextProvider = nextProviders
        .where((p) => p.id == nextProviderId)
        .firstOrNull;
    final modelCap = registry.capability<ProviderCapability>(nextCli);
    final nextModel =
        modelCap?.defaultModel(
          provider: nextProvider,
          providerId: nextProviderId,
        ) ??
        '';
    setState(() {
      _cli = nextCli;
      _providerId = nextProviderId;
      _modelId = nextModel;
      _effortId = '';
    });
  }

  void _applyProvider(String value) {
    final registry = CliToolRegistryScope.of(context);
    final appProviders = context.read<AppProviderCubit>().state;
    final providers = aiFeatureProvidersForCli(
      _cli.agentId,
      appProviders,
      registry,
    );
    final nextProvider = providers.where((p) => p.id == value).firstOrNull;
    final modelCap = registry.capability<ProviderCapability>(_cli);
    final nextModel =
        modelCap?.defaultModel(provider: nextProvider, providerId: value) ?? '';
    setState(() {
      _providerId = value;
      _modelId = nextModel;
      _effortId = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final registry = CliToolRegistryScope.of(context);
    final dropdownDeco = TpSelectDecorations.themed(context);
    final appProviders = context.watch<AppProviderCubit>().state;
    final allPresets = context.watch<CliPresetsCubit>().state.presets;
    final eligiblePresets = globalPresetPickerItems(allPresets);
    final currentPresetToken = _activePresetId ?? kPresetLaunchCustomOption;
    final presetDropdownItems = presetLaunchDropdownItems(
      mode: PresetLaunchPickerMode.withCustomOption,
      eligiblePresets: eligiblePresets,
    );
    final providers = aiFeatureProvidersForCli(
      _cli.agentId,
      appProviders,
      registry,
    );

    return TpDialog(
      maxWidth: 680,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: widget.title),
          const SizedBox(height: 16),
          TpCard.outlined(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PresetLaunchPickerField(
                  mode: PresetLaunchPickerMode.withCustomOption,
                  items: presetDropdownItems,
                  currentToken: currentPresetToken,
                  eligiblePresets: eligiblePresets,
                  registry: registry,
                  providerState: appProviders,
                  decoration: dropdownDeco,
                  onChanged: _applyPresetChoice,
                ),
                if (!_isPresetActive)
                  CliLaunchCustomFields(
                    catalogCli: _cli,
                    providers: providers,
                    providerId: _providerId,
                    modelId: _modelId,
                    effortId: _effortId,
                    registry: registry,
                    cliFieldKind: CliLaunchCliFieldKind.toolList,
                    cliItems: _cliItems(registry),
                    onCliChanged: _applyCli,
                    effortContext: CliLaunchEffortContext.standalone,
                    effortSubtitle: l10n.workspace.cliEffortLevelSubtitle,
                    effortAllowInherit: true,
                    effortInheritLabel: l10n.workspace.cliEffortInheritHint,
                    providerTitle: l10n.provider.provider,
                    modelTitle: l10n.ai.featureModelLabel,
                    effortTitle: l10n.ai.featureEffortLabel,
                    dropdownKeyPrefix: 'ai-feature-${widget.feature.key}',
                    decoration: dropdownDeco,
                    onProviderChanged: _applyProvider,
                    onModelChanged: (value) => setState(() {
                      _modelId = value.trim();
                      if (!workspaceCliShowsEffortPicker(
                        registry: registry,
                        cli: _cli,
                        provider: providers
                            .where((p) => p.id == _providerId)
                            .firstOrNull,
                        model: _modelId,
                      )) {
                        _effortId = '';
                      }
                    }),
                    onEffortChanged: (value) =>
                        setState(() => _effortId = value.trim()),
                  ),
              ],
            ),
          ),
          TpDialogActions(
            children: [
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  showDialog<void>(
                    context: context,
                    builder: (_) => const CliPresetsManageDialog(),
                  );
                },
                child: Text(l10n.team.defaultPresetManage),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: _isPresetActive || _providerId.trim().isNotEmpty
                    ? _save
                    : null,
                child: Text(l10n.save),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _defaultProviderIdForCli(
  AgentIdentityRef cli,
  List<AppProviderConfig> providers,
  AppProviderState appProviders,
) {
  final global = appProviders.selectedProviderIdByCli[cli.agentId];
  if (global != null && providers.any((p) => p.id == global)) {
    return global;
  }
  return providers.firstOrNull?.id ?? '';
}
