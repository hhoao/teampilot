import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../cubits/app_provider_cubit.dart';
import '../../../cubits/cli_presets_cubit.dart';
import '../../../cubits/launch_profile_cubit.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../models/app_provider_config.dart';
import '../../../models/cli_preset.dart';
import '../../../models/team_config.dart';
import '../../../services/app/onboarding_service.dart';
import '../../../services/cli/registry/cli_display_name.dart';
import '../../../services/cli/registry/cli_tool_registry_scope.dart';
import '../../../widgets/app_provider/brand_dropdown_rows.dart';
import '../../../widgets/app_provider/cli_effort_picker_field.dart';
import '../../../widgets/app_provider/provider_model_picker_field.dart';
import '../../../widgets/cli/cli_brand_icon.dart';
import '../../home_workspace/workspace/config/cli_preset_provider_navigation.dart';
import '../../home_workspace/workspace/config/workspace_cli_config_helpers.dart';
import '../../home_workspace/workspace/config/workspace_cli_effort_helpers.dart';
import 'onboarding_step_scaffold.dart';
import 'package:shared_ui/shared_ui.dart';

class OnboardingDefaultPresetStep extends StatefulWidget {
  const OnboardingDefaultPresetStep({super.key, this.isActive = true});

  final bool isActive;

  @override
  State<OnboardingDefaultPresetStep> createState() =>
      OnboardingDefaultPresetStepState();
}

class OnboardingDefaultPresetStepState
    extends State<OnboardingDefaultPresetStep> {
  final _formKey = GlobalKey<TpFormState>();
  String? _presetId;
  late AgentIdentityRef _cli;
  late String _providerId;
  late String _modelId;
  late String _effortId;
  var _hasSyncedFromState = false;

  @override
  void initState() {
    super.initState();
    _cli = kDefaultCli;
    _providerId = '';
    _modelId = '';
    _effortId = '';
    if (widget.isActive) {
      _scheduleSyncFromState();
    }
  }

  @override
  void didUpdateWidget(OnboardingDefaultPresetStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _scheduleSyncFromState();
    }
  }

  void _scheduleSyncFromState() {
    if (_hasSyncedFromState) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncFromState());
  }

  List<CliPreset> get _presets => context.read<CliPresetsCubit>().state.presets;

  List<AppProviderConfig> _providersForCli(AgentIdentityRef cli) =>
      context.read<AppProviderCubit>().state.providersFor(cli.agentId);

  AppProviderConfig? _selectedProvider() {
    final providers = _providersForCli(_cli);
    if (providers.isEmpty) return null;
    for (final provider in providers) {
      if (provider.id == _providerId) return provider;
    }
    return providers.first;
  }

  /// Keeps [_providerId]/[_modelId] aligned with an available provider for [cli].
  void _selectProviderForCli(
    AgentIdentityRef cli, {
    String preferredProviderId = '',
    String preferredModelId = '',
  }) {
    final providers = _providersForCli(cli);
    final preferred = preferredProviderId.trim();
    final provider = preferred.isEmpty
        ? providers.firstOrNull
        : providers.where((p) => p.id == preferred).firstOrNull ??
              providers.firstOrNull;
    _providerId = provider?.id ?? '';
    final preferredModel = preferredModelId.trim();
    if (preferredModel.isNotEmpty && provider != null) {
      _modelId = preferredModel;
    } else {
      _modelId = provider?.defaultModel.trim() ?? '';
    }
  }

  void _loadFieldsFromPreset(CliPreset preset) {
    _presetId = preset.id;
    _cli = legacyCliOf(preset.cli);
    _effortId = preset.effort;
    _selectProviderForCli(
      legacyCliOf(preset.cli),
      preferredProviderId: preset.provider,
      preferredModelId: preset.model,
    );
  }

  void _syncFromState() {
    if (!mounted || _hasSyncedFromState) return;
    _hasSyncedFromState = true;
    final presets = _presets;
    CliPreset? initialPreset = presets.firstOrNull;

    if (initialPreset != null) {
      _loadFieldsFromPreset(initialPreset);
    } else {
      _presetId = null;
      _cli = kDefaultCli;
      _effortId = '';
      final appProvider = context.read<AppProviderCubit>();
      final preferred =
          appProvider.state.selectedProviderIdByCli[const AgentId('claude')]
              ?.trim() ??
          '';
      _selectProviderForCli(const AgentId('claude'),
          preferredProviderId: preferred);
    }
    setState(() {});
  }

  void _openProviderConfig(BuildContext context) {
    openCliPresetProviderConfig(context, cli: _cli, dialogPops: 0);
  }

  Future<void> commitSelection() async {
    if (!mounted) return;
    final l10n = context.l10n;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_providerId.trim().isEmpty) return;

    final name = l10n.onboarding.defaultPresetDefaultName;
    final presetsCubit = context.read<CliPresetsCubit>();
    final launchCubit = context.read<LaunchProfileCubit>();
    final appProviderCubit = context.read<AppProviderCubit>();

    String presetId = _presetId ?? '';
    if (presetId.isNotEmpty) {
      await presetsCubit.updatePreset(
        id: presetId,
        name: name,
        cli: _cli,
        provider: _providerId,
        model: _modelId,
        effort: _effortId,
      );
    } else {
      final before = presetsCubit.state.presets.map((p) => p.id).toSet();
      await presetsCubit.addPreset(
        name: name,
        cli: _cli,
        provider: _providerId,
        model: _modelId,
        effort: _effortId,
      );
      CliPreset? created;
      for (final preset in presetsCubit.state.presets) {
        if (!before.contains(preset.id)) {
          created = preset;
          break;
        }
      }
      created ??= presetsCubit.state.presets
          .where((p) => p.name == name && legacyCliOf(p.cli) == _cli)
          .firstOrNull;
      if (created == null) return;
      presetId = created.id;
      _presetId = presetId;
    }

    await OnboardingService.applyDefaultPreset(
      presetId: presetId,
      cliPresetsCubit: presetsCubit,
      launchProfileCubit: launchCubit,
      appProviderCubit: appProviderCubit,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final registry = CliToolRegistryScope.of(context);
    final dropdownDeco = TpSelectDecorations.themed(context);
    final providers = _providersForCli(_cli);
    final selectedProvider = _selectedProvider();
    final hideModelPicker = workspaceCliHidesModelPicker(
      registry,
      _cli,
      selectedProvider,
    );
    final showEffortPicker = workspaceCliShowsEffortPicker(
      registry: registry,
      cli: _cli,
      provider: selectedProvider,
      model: _modelId,
    );

    final cliPicker = TpPreferenceRow(
      title: l10n.team.cliLabel,
      trailing: TpCompactSelect<String>(
        value: _cli.value,
        entries: [
          for (final def in registry.launchable)
            (def.id.value, cliDisplayName(def, l10n)),
        ],
        itemBuilder: (context, value) {
          final cli = AgentId(value);
          final def = registry.tryGet(cli);
          return Row(
            children: [
              CliBrandIcon(
                cli: cli,
                label: def != null ? cliDisplayName(def, l10n) : cli.value,
                size: 20,
                borderRadius: 5,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  def != null ? cliDisplayName(def, l10n) : cli.value,
                ),
              ),
            ],
          );
        },
        onChanged: (value) {
          if (value == null) return;
          setState(() {
            _cli = AgentId(value);
            _effortId = '';
            _selectProviderForCli(_cli);
          });
        },
      ),
      // Keep a divider when provider fields follow; omit when empty.
      showDividerBelow: providers.isNotEmpty,
    );

    return OnboardingStepScaffold(
      title: l10n.onboarding.defaultPresetTitle,
      subtitle: providers.isEmpty
          ? l10n.onboarding.defaultPresetEmpty
          : l10n.onboarding.defaultPresetSubtitle,
      body: TpCard.outlined(
        child: TpForm(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              cliPicker,
              if (providers.isNotEmpty) ...[
                TpPreferenceRow(
                  title: l10n.provider.provider,
                  trailing: TpSelectFormField<String>(
                    key: ValueKey('provider-form-$_cli'),
                    id: 'provider',
                    items: providers.map((p) => p.id).toList(),
                    initialValue:
                        selectedProvider?.id ?? providers.firstOrNull?.id,
                    hintText: l10n.selectProvider,
                    onEmptyTap: () => _openProviderConfig(context),
                    validator: (value) =>
                        (value == null || value.trim().isEmpty)
                        ? l10n.selectProvider
                        : null,
                    onChanged: (value) {
                      setState(() {
                        _effortId = '';
                        _selectProviderForCli(
                          _cli,
                          preferredProviderId: value ?? '',
                        );
                      });
                    },
                    itemLabel: (value) {
                      for (final p in providers) {
                        if (p.id == value) return p.name;
                      }
                      return value;
                    },
                    itemBuilder: providerDropdownItemBuilder(
                      providers: providers,
                      labelFor: (id) =>
                          providers
                              .where((p) => p.id == id)
                              .map((p) => p.name)
                              .firstOrNull ??
                          id,
                    ),
                  ),
                  showDividerBelow: !hideModelPicker || showEffortPicker,
                ),
                if (!hideModelPicker)
                  TpPreferenceRow(
                    title: l10n.defaultModel,
                    trailing: selectedProvider == null
                        ? Text(
                            l10n.selectModel,
                            style: TpTextStyles.of(context).md.copyWith(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          )
                        : ProviderModelPickerField(
                            cli: _cli,
                            providerId: selectedProvider.id,
                            provider: selectedProvider,
                            value: _modelId,
                            hintText: l10n.selectModel,
                            decoration: dropdownDeco,
                            onChanged: (value) {
                              setState(() => _modelId = value);
                            },
                          ),
                    showDividerBelow: showEffortPicker,
                  ),
                if (showEffortPicker)
                  TpPreferenceRow(
                    title: l10n.workspace.cliEffortLevel,
                    trailing: CliEffortPickerField(
                      cli: _cli,
                      value: _effortId,
                      provider: selectedProvider,
                      model: _modelId,
                      allowInherit: true,
                      inheritLabel: l10n.workspace.cliEffortInheritHint,
                      decoration: dropdownDeco,
                      onChanged: (value) {
                        setState(() => _effortId = value.trim());
                      },
                    ),
                    showDividerBelow: false,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
