import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../widgets/settings/configured_status_badge.dart';
import '../../cubits/app_provider_cubit.dart';
import '../../cubits/cli_presets_cubit.dart';
import '../../cubits/launch_profile_cubit.dart';
import '../../services/launch_profile/team/launch_profile_selectors.dart';
import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../services/cli/preset_resolver.dart';
import '../../services/cli/agent_capability_catalog.dart';
import '../../services/cli/cli_display_name.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../widgets/app_provider/provider_brand_icon.dart';
import '../../widgets/cli/cli_brand_icon.dart';
import '../../widgets/cli_launch_config/cli_launch_custom_fields.dart';
import '../../widgets/cli_launch_config/member_launch_config_kind.dart';
import '../../widgets/cli_launch_config/member_launch_config_type_field.dart';
import '../../widgets/cli_launch_config/preset_launch_picker_field.dart';
import '../home_workspace/workspace/config/workspace_cli_config_helpers.dart';
import 'team_config_helpers.dart';
import 'team_member_launch_config_helpers.dart';

/// Summary row + configure dialog for member CLI / provider / model / effort.
class MemberLaunchConfigRow extends StatelessWidget {
  const MemberLaunchConfigRow({
    required this.teamId,
    required this.memberId,
    this.showDividerBelow = true,
    super.key,
  });

  final String teamId;
  final String memberId;
  final bool showDividerBelow;

  @override
  Widget build(BuildContext context) {
    return BlocSelector<
      LaunchProfileCubit,
      LaunchProfileState,
      MemberLaunchContext?
    >(
      selector: (state) =>
          LaunchProfileSelectors.memberLaunchContext(state, teamId, memberId),
      builder: (context, launchContext) {
        if (launchContext == null) return const SizedBox.shrink();
        return _MemberLaunchConfigRowBody(
          launchContext: launchContext,
          showDividerBelow: showDividerBelow,
        );
      },
    );
  }
}

class _MemberLaunchConfigRowBody extends StatelessWidget {
  const _MemberLaunchConfigRowBody({
    required this.launchContext,
    required this.showDividerBelow,
  });

  final MemberLaunchContext launchContext;
  final bool showDividerBelow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final registry = AgentCatalogScope.of(context);
    final cubit = context.read<LaunchProfileCubit>();
    final team = LaunchProfileSelectors.teamById(
      cubit.state,
      launchContext.teamId,
    );
    final member = LaunchProfileSelectors.memberById(
      team,
      launchContext.memberId,
    );
    if (team == null || member == null) return const SizedBox.shrink();

    final presets = context.select<CliPresetsCubit, List<CliPreset>>(
      (c) => c.state.presets,
    );
    final catalogCli = memberCustomCatalogCli(team, member);
    final catalogDef = registry.tryGet(
      resolveMemberLaunch(
        team: team,
        member: member,
        globalPresets: presets,
      ).cli,
    );
    final providers = context.select<AppProviderCubit, List<AppProviderConfig>>(
      (c) => c.state.providersFor(catalogCli).toList(growable: false),
    );
    final resolved = resolveMemberLaunch(
      team: team,
      member: member,
      globalPresets: presets,
    );
    AppProviderConfig? selectedProvider;
    final prov = resolved.provider.trim();
    if (prov.isNotEmpty) {
      for (final p in providers) {
        if (p.id == prov) {
          selectedProvider = p;
          break;
        }
      }
    }
    final hidesModelPicker = workspaceCliHidesModelPicker(
      registry,
      resolved.cli,
      selectedProvider,
    );
    final configured = memberLaunchIsConfigured(
      team: team,
      member: member,
      registry: registry,
      presets: presets,
      provider: selectedProvider,
    );
    final configLine = memberLaunchConfigLine(
      l10n: l10n,
      registry: registry,
      team: team,
      member: member,
      configured: configured,
      provider: selectedProvider,
      hidesModelPicker: hidesModelPicker,
      presets: presets,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              configured &&
                      selectedProvider != null &&
                      selectedProvider.icon.isNotEmpty
                  ? ProviderBrandIcon.fromConfig(
                      selectedProvider,
                      size: 40,
                      borderRadius: 10,
                    )
                  : catalogDef != null
                  ? CliBrandIcon(
                      cli: catalogCli,
                      definition: catalogDef,
                      label: cliDisplayName(
                        catalogDef.id,
                        l10n,
                        registry: registry,
                      ),
                      size: 40,
                      borderRadius: 10,
                    )
                  : _LaunchIcon(),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            l10n.member.launchConfigTitle,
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
                    if (!configured)
                      Text(
                        l10n.member.launchConfigSubtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: styles.smColored(cs.onSurfaceVariant),
                      ),
                    const SizedBox(height: 2),
                    if (configured)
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
                onPressed: () => showMemberLaunchConfigureDialog(
                  context,
                  team: team,
                  member: member,
                  cubit: cubit,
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

class _LaunchIcon extends StatelessWidget {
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
      child: Icon(Icons.rocket_launch_outlined, size: 22, color: cs.primary),
    );
  }
}

/// Opens member launch-config edit; returns the updated team on save, `null`
/// on cancel. The dialog persists via [cubit] (callers may ignore the return).
Future<TeamProfile?> showMemberLaunchConfigureDialog(
  BuildContext context, {
  required TeamProfile team,
  required TeamMemberConfig member,
  required LaunchProfileCubit cubit,
}) {
  return showDialog<TeamProfile?>(
    context: context,
    builder: (ctx) =>
        MemberLaunchConfigureDialog(team: team, member: member, cubit: cubit),
  );
}

class MemberLaunchConfigureDialog extends StatefulWidget {
  const MemberLaunchConfigureDialog({
    required this.team,
    required this.member,
    required this.cubit,
    super.key,
  });

  final TeamProfile team;
  final TeamMemberConfig member;
  final LaunchProfileCubit cubit;

  @override
  State<MemberLaunchConfigureDialog> createState() =>
      _MemberLaunchConfigureDialogState();
}

class _MemberLaunchConfigureDialogState
    extends State<MemberLaunchConfigureDialog> {
  late String _cliToken;
  late String _providerId;
  late String _modelId;
  late String _effortId;
  late MemberLaunchConfigKind _configKind;
  late String _presetToken;
  var _saving = false;
  final _formKey = GlobalKey<TpFormState>();

  @override
  void initState() {
    super.initState();
    _cliToken = widget.member.cli?.value ?? '';
    _providerId = widget.member.provider;
    _modelId = widget.member.model;
    _effortId = widget.member.effort;
    _configKind = memberLaunchConfigKind(widget.member);
    _presetToken = memberLaunchPresetToken(widget.member);
  }

  AgentId _customCatalogCli(TeamProfile team) {
    if (team.teamMode == TeamMode.mixed && _cliToken.isNotEmpty) {
      return decodeRegisteredAgentId(AgentCatalogScope.of(context), _cliToken);
    }
    return team.cli;
  }

  void _applyConfigKind(MemberLaunchConfigKind kind) {
    setState(() {
      _configKind = kind;
      switch (kind) {
        case MemberLaunchConfigKind.inheritTeam:
          break;
        case MemberLaunchConfigKind.custom:
          _cliToken = widget.member.cli?.value ?? '';
          _providerId = widget.member.provider;
          _modelId = widget.member.model;
          _effortId = widget.member.effort;
        case MemberLaunchConfigKind.preset:
          _ensurePresetTokenSelected(
            context.read<CliPresetsCubit>().state.presets,
          );
      }
    });
  }

  void _ensurePresetTokenSelected(List<CliPreset> allPresets) {
    final eligiblePresetList = teamPresetPickerItems(
      team: widget.team,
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
        _cliToken = preset.cli.value;
        break;
      }
    }
  }

  void _applyCatalogCliChange(String token) {
    setState(() {
      _cliToken = token;
      _providerId = '';
      _modelId = '';
      _effortId = '';
    });
    // The provider field stays mounted across the CLI switch; clear its stale
    // form value so save-time validation sees the reset instead of the
    // previous catalog's provider id.
    _formKey.currentState?.setFieldValue('custom-provider', '');
  }

  /// Applies a preset choice when configuration type is [MemberLaunchConfigKind.preset].
  void _applyPresetChoice(String token, List<CliPreset> allPresets) {
    AgentId? syncCli;
    for (final preset in allPresets) {
      if (preset.id == token) {
        syncCli = preset.cli;
        break;
      }
    }
    setState(() {
      _configKind = MemberLaunchConfigKind.preset;
      _presetToken = token;
      if (syncCli != null) _cliToken = syncCli.value;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    TeamProfile? updated;
    try {
      switch (_configKind) {
        case MemberLaunchConfigKind.custom:
          final mixed = widget.team.teamMode == TeamMode.mixed;
          final nextCli = mixed && _cliToken.isNotEmpty
              ? decodeRegisteredAgentId(
                  AgentCatalogScope.of(context),
                  _cliToken,
                )
              : null;
          updated = await widget.cubit.updateMember(
            widget.member.id,
            widget.member.copyWith(
              cli: nextCli,
              updateCli: mixed,
              provider: _providerId,
              model: _modelId,
              effort: _effortId,
              updateEffort: true,
              activePresetId: null,
              updateActivePresetId: true,
            ),
          );
        case MemberLaunchConfigKind.preset:
          final allPresets = context.read<CliPresetsCubit>().state.presets;
          _ensurePresetTokenSelected(allPresets);
          if (_presetToken.isEmpty) {
            _formKey.currentState?.setFieldError(
              'preset-token',
              context.l10n.formFieldRequired,
            );
            return;
          }
          AgentId? syncCli;
          for (final preset in allPresets) {
            if (preset.id == _presetToken) {
              syncCli = preset.cli;
              break;
            }
          }
          updated = await widget.cubit.setMemberActivePreset(
            widget.member.id,
            _presetToken,
            syncCli: syncCli,
          );
        case MemberLaunchConfigKind.inheritTeam:
          updated = await widget.cubit.setMemberActivePreset(
            widget.member.id,
            TeamProfile.inheritPresetId,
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
    final registry = AgentCatalogScope.of(context);
    final dropdownDeco = TpSelectDecorations.themed(context);
    final allPresets = context.watch<CliPresetsCubit>().state.presets;
    final team = widget.team;
    final member = widget.member;
    final isCustom = _configKind == MemberLaunchConfigKind.custom;
    final mixed = team.teamMode == TeamMode.mixed;
    final catalogCli = isCustom
        ? _customCatalogCli(team)
        : memberCustomCatalogCli(team, member);
    final eligiblePresetList = teamPresetPickerItems(
      team: team,
      allPresets: allPresets,
    );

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
        .providersFor(catalogCli)
        .toList(growable: false);
    final mixedMemberCliItems = mixed
        ? registry.launchable.map((d) => d.id.value).toList(growable: false)
        : const <String>[];
    final providerState = context.watch<AppProviderCubit>().state;

    return TpDialog(
      maxWidth: 680,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.member.launchConfigTitle),
          const SizedBox(height: 16),
          TpCard.outlined(
            child: TpForm(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MemberLaunchConfigTypeField(
                    currentKind: _configKind,
                    decoration: dropdownDeco,
                    showDividerBelow:
                        _configKind == MemberLaunchConfigKind.custom,
                    onChanged: _applyConfigKind,
                  ),
                  if (_configKind == MemberLaunchConfigKind.inheritTeam)
                    MemberLaunchInheritSummary(
                      team: team,
                      presets: allPresets,
                      registry: registry,
                      providerState: providerState,
                    ),
                  if (_configKind == MemberLaunchConfigKind.preset &&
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
                          _applyPresetChoice(token, allPresets);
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
                        catalogCli: catalogCli,
                        providers: providers,
                        providerId: _providerId,
                        modelId: _modelId,
                        effortId: _effortId,
                        registry: registry,
                        cliFieldKind: mixed
                            ? CliLaunchCliFieldKind.mixedMember
                            : CliLaunchCliFieldKind.hidden,
                        mixedMemberCliItems: mixedMemberCliItems,
                        cliToken: _cliToken,
                        onMixedCliTokenChanged: _applyCatalogCliChange,
                        team: team,
                        member: member,
                        effortContext: CliLaunchEffortContext.member,
                        effortSubtitle: l10n.member.effortLevelSubtitle,
                        effortAllowInherit: false,
                        effortTitle: l10n.member.effortLevel,
                        dropdownKeyPrefix: 'member-launch',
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
                            cli: catalogCli,
                            placement: EffortPickerPlacement.member,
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
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: _saving
                    ? null
                    : (_configKind == MemberLaunchConfigKind.preset &&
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
