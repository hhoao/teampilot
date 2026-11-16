import 'package:teampilot_common/agent_id.dart';
import 'dart:async';

import 'package:teampilot/models/agent_identity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../cubits/cli_presets_cubit.dart';
import '../../cubits/launch_profile_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/team_config.dart';
import '../../services/cli/preset_resolver.dart';
import '../../services/cli/registry/capabilities/provider_capability.dart';
import '../../services/cli/registry/cli_tool_registry_scope.dart';
import '../../widgets/cli_launch_config/cli_launch_custom_fields.dart';
import '../../widgets/cli_launch_config/member_launch_config_type_field.dart';
import '../../widgets/cli_launch_config/preset_launch_picker_field.dart';
import '../../widgets/cli_launch_config/team_launch_config_kind.dart';
import '../../widgets/cli_launch_config/team_launch_config_type_field.dart';
import '../home_workspace/workspace/config/cli_presets_manage_dialog.dart';
import 'team_config_helpers.dart';

/// Opens team default launch-config edit; returns the updated team on save,
/// `null` on cancel. The dialog persists via [cubit] (callers may ignore the
/// return value).
Future<TeamProfile?> openTeamDefaultPresetConfigureDialog(
  BuildContext context, {
  required TeamProfile team,
  required LaunchProfileCubit cubit,
}) {
  return showDialog<TeamProfile?>(
    context: context,
    builder: (_) => TeamDefaultPresetConfigureDialog(team: team, cubit: cubit),
  );
}

class TeamDefaultPresetConfigureDialog extends StatefulWidget {
  const TeamDefaultPresetConfigureDialog({
    required this.team,
    required this.cubit,
    super.key,
  });

  final TeamProfile team;
  final LaunchProfileCubit cubit;

  @override
  State<TeamDefaultPresetConfigureDialog> createState() =>
      _TeamDefaultPresetConfigureDialogState();
}

class _TeamDefaultPresetConfigureDialogState
    extends State<TeamDefaultPresetConfigureDialog> {
  late AgentIdentityRef _catalogCli;
  late String _providerId;
  late String _modelId;
  late String _effortId;
  late TeamLaunchConfigKind _configKind;
  late String _presetToken;
  var _saving = false;
  final _formKey = GlobalKey<TpFormState>();

  @override
  void initState() {
    super.initState();
    _catalogCli = legacyCliOf(widget.team.cli);
    _providerId = widget.team.providerForCli(_catalogCli.agentId);
    _modelId = widget.team.modelForCli(_catalogCli.agentId);
    _effortId = widget.team.effortForCli(_catalogCli.agentId);
    _configKind = teamLaunchConfigKind(widget.team);
    _presetToken = teamLaunchPresetToken(widget.team);
  }

  TeamProfile get _baselineTeam => widget.team;

  void _applyCatalogCliChange(AgentIdentityRef cli) {
    final nextProviderId = _baselineTeam.providerForCli(cli.agentId);
    setState(() {
      _catalogCli = cli;
      _providerId = nextProviderId;
      _modelId = _baselineTeam.modelForCli(cli.agentId);
      _effortId = _baselineTeam.effortForCli(cli.agentId);
    });
    // The provider field stays mounted across the CLI switch; sync its form
    // value with the reset state so save-time validation cannot pass on the
    // previous catalog's stale provider id.
    _formKey.currentState?.setFieldValue('custom-provider', nextProviderId);
  }

  void _applyConfigKind(TeamLaunchConfigKind kind) {
    setState(() {
      _configKind = kind;
      if (kind == TeamLaunchConfigKind.custom) {
        _providerId = _baselineTeam.providerForCli(_catalogCli.agentId);
        _modelId = _baselineTeam.modelForCli(_catalogCli.agentId);
        _effortId = _baselineTeam.effortForCli(_catalogCli.agentId);
      } else if (kind == TeamLaunchConfigKind.preset) {
        _ensurePresetTokenSelected();
      }
    });
  }

  void _ensurePresetTokenSelected() {
    final allPresets = context.read<CliPresetsCubit>().state.presets;
    final eligiblePresetList = teamPresetPickerItems(
      team: _baselineTeam,
      allPresets: allPresets,
    );
    final presetDropdownItems = presetLaunchDropdownItems(
      mode: PresetLaunchPickerMode.presetOnly,
      eligiblePresets: eligiblePresetList,
    );
    _presetToken = effectivePresetLaunchToken(
      currentToken: _presetToken,
      dropdownItems: presetDropdownItems,
    );
    for (final preset in allPresets) {
      if (preset.id == _presetToken) {
        _catalogCli = legacyCliOf(preset.cli);
        break;
      }
    }
  }

  void _applyPresetChoice(String token) {
    AgentIdentityRef? syncCli;
    for (final preset in context.read<CliPresetsCubit>().state.presets) {
      if (preset.id == token) {
        syncCli = legacyCliOf(preset.cli);
        break;
      }
    }
    setState(() {
      _configKind = TeamLaunchConfigKind.preset;
      _presetToken = token;
      if (syncCli != null) _catalogCli = syncCli;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    TeamProfile? updated;
    try {
      if (_configKind == TeamLaunchConfigKind.custom) {
        updated = await widget.cubit.updateTeamCustomLaunch(
          catalogCli: _catalogCli,
          defaultCli: _baselineTeam.teamMode == TeamMode.mixed
              ? _catalogCli
              : null,
          providerId: _providerId,
          model: _modelId,
          effort: _effortId,
        );
      } else {
        _ensurePresetTokenSelected();
        if (_presetToken.isEmpty) {
          _formKey.currentState?.setFieldError(
            'preset-token',
            context.l10n.formFieldRequired,
          );
          return;
        }
        AgentIdentityRef? syncCli;
        for (final preset in context.read<CliPresetsCubit>().state.presets) {
          if (preset.id == _presetToken) {
            syncCli = legacyCliOf(preset.cli);
            break;
          }
        }
        updated = await widget.cubit.setTeamActivePreset(
          _presetToken,
          syncCli: syncCli,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(updated);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final registry = CliToolRegistryScope.of(context);
    final dropdownDeco = TpSelectDecorations.themed(context);
    final team = _baselineTeam;
    final allPresets = context.watch<CliPresetsCubit>().state.presets;
    final eligiblePresetList = teamPresetPickerItems(
      team: team,
      allPresets: allPresets,
    );
    final isCustom = _configKind == TeamLaunchConfigKind.custom;
    final presetDropdownItems = presetLaunchDropdownItems(
      mode: PresetLaunchPickerMode.presetOnly,
      eligiblePresets: eligiblePresetList,
    );
    final effectivePresetToken = effectivePresetLaunchToken(
      currentToken: _presetToken,
      dropdownItems: presetDropdownItems,
    );
    final providers = context
        .watch<AppProviderCubit>()
        .state
        .providersFor(_catalogCli.agentId)
        .toList(growable: false);
    final mixed = team.teamMode == TeamMode.mixed;
    final cliItems = mixed
        ? registry.launchable.map((d) => d.id).toList(growable: false)
        : <AgentIdentityRef>[];
    final providerState = context.watch<AppProviderCubit>().state;

    return TpDialog(
      maxWidth: 680,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.team.defaultPresetLabel),
          const SizedBox(height: 16),
          TpCard.outlined(
            child: TpForm(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TeamLaunchConfigTypeField(
                    currentKind: _configKind,
                    decoration: dropdownDeco,
                    showDividerBelow: isCustom,
                    onChanged: _applyConfigKind,
                  ),
                  if (_configKind == TeamLaunchConfigKind.preset &&
                      presetDropdownItems.isNotEmpty)
                    TpFormField<String>(
                      id: 'preset-token',
                      initialValue: effectivePresetToken,
                      builder: (state) => MemberLaunchPresetField(
                        items: presetDropdownItems,
                        currentToken: state.value ?? effectivePresetToken,
                        eligiblePresets: eligiblePresetList,
                        registry: registry,
                        providerState: providerState,
                        decoration: dropdownDeco,
                        onChanged: (token) {
                          state.didChange(token);
                          _applyPresetChoice(token);
                        },
                      ),
                      validator: (value) => (value == null || value.isEmpty)
                          ? context.l10n.formFieldRequired
                          : null,
                    ),
                  if (isCustom)
                    TpFormField<String>(
                      id: 'custom-provider',
                      initialValue: _providerId,
                      builder: (state) => CliLaunchCustomFields(
                        catalogCli: _catalogCli,
                        providers: providers,
                        providerId: _providerId,
                        modelId: _modelId,
                        effortId: _effortId,
                        registry: registry,
                        cliFieldKind: mixed
                            ? CliLaunchCliFieldKind.mixedTeam
                            : CliLaunchCliFieldKind.hidden,
                        cliItems: cliItems,
                        cliSubtitle: mixed
                            ? l10n.team.defaultCliMixedSubtitle
                            : null,
                        onCliChanged: _applyCatalogCliChange,
                        team: team,
                        effortContext: CliLaunchEffortContext.team,
                        effortSubtitle: l10n.team.defaultDialogEffortSubtitle,
                        dropdownKeyPrefix: 'team-launch',
                        decoration: dropdownDeco,
                        providerHasError:
                            state.hasError && _providerId.trim().isEmpty,
                        onProviderChanged: (value) {
                          state.didChange(value);
                          setState(() {
                            _providerId = value;
                            _modelId = '';
                            _effortId = '';
                          });
                        },
                        onModelChanged: (value) => setState(() {
                          _modelId = value.trim();
                          if (!teamShowsEffortPicker(
                            context,
                            cli: _catalogCli,
                            placement: EffortPickerPlacement.team,
                            model: _modelId,
                          )) {
                            _effortId = '';
                          }
                        }),
                        onEffortChanged: (value) =>
                            setState(() => _effortId = value.trim()),
                      ),
                      validator: (value) =>
                          (value == null || value.trim().isEmpty)
                          ? context.l10n.selectProvider
                          : null,
                    ),
                ],
              ),
            ),
          ),
          TpDialogActions(
            children: [
              TextButton(
                onPressed: _saving
                    ? null
                    : () {
                        Navigator.of(context).pop();
                        showDialog<void>(
                          context: context,
                          builder: (_) => CliPresetsManageDialog(
                            lockCli: team.teamMode == TeamMode.native
                                ? legacyCliOf(team.cli)
                                : null,
                          ),
                        );
                      },
                child: Text(l10n.team.defaultPresetManage),
              ),
              TextButton(
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: _saving
                    ? null
                    : (_configKind == TeamLaunchConfigKind.preset &&
                              presetDropdownItems.isEmpty
                          ? null
                          : () => unawaited(_save())),
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(l10n.save),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
