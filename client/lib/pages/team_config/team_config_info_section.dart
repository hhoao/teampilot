import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../widgets/settings/configured_status_badge.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../cubits/cli_presets_cubit.dart';
import '../../cubits/launch_profile_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../utils/ui/app_keys.dart';
import '../../utils/debounce/debounce.dart';
import '../../services/cli/cli_display_name.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../widgets/app_provider/cli_effort_picker_field.dart';
import '../../widgets/app_provider/provider_brand_icon.dart';
import '../../widgets/cli/cli_brand_icon.dart';
import 'team_delete_confirm_dialog.dart';
import '../home_workspace/workspace/config/workspace_cli_config_helpers.dart';
import 'team_config_helpers.dart';
import 'team_config_persist_constants.dart';
import 'team_default_preset_configure_dialog.dart';

class TeamInfoSection extends StatefulWidget {
  const TeamInfoSection({super.key, required this.team, required this.cubit});

  final TeamProfile team;
  final LaunchProfileCubit cubit;

  @override
  State<TeamInfoSection> createState() => TeamInfoSectionState();
}

class TeamInfoSectionState extends State<TeamInfoSection> {
  late TextEditingController _descCtl;
  late TextEditingController _argsCtl;
  late FocusNode _descFocus;
  late FocusNode _argsFocus;
  late Debouncer _persistDebouncer;
  late String _trackedTeamId;

  @override
  void initState() {
    super.initState();
    _persistDebouncer = Debouncer(
      tag: 'team_info_${widget.team.id}',
      duration: kTeamConfigTextPersistDebounce,
    );
    _descFocus = FocusNode()..addListener(_onDescFocusChanged);
    _argsFocus = FocusNode()..addListener(_onArgsFocusChanged);
    _descCtl = TextEditingController(text: widget.team.description);
    _argsCtl = TextEditingController(text: widget.team.extraArgs);
    _trackedTeamId = widget.team.id;
  }

  @override
  void didUpdateWidget(covariant TeamInfoSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.team.id != _trackedTeamId) {
      _trackedTeamId = widget.team.id;
      _persistDebouncer.cancel();
      _descCtl.text = widget.team.description;
      _argsCtl.text = widget.team.extraArgs;
      return;
    }
    if (!_descFocus.hasFocus && widget.team.description != _descCtl.text) {
      _descCtl.text = widget.team.description;
    }
    if (!_argsFocus.hasFocus && widget.team.extraArgs != _argsCtl.text) {
      _argsCtl.text = widget.team.extraArgs;
    }
  }

  @override
  void dispose() {
    _flushPersist();
    _persistDebouncer.dispose();
    _descFocus.dispose();
    _argsFocus.dispose();
    _descCtl.dispose();
    _argsCtl.dispose();
    super.dispose();
  }

  void _onDescFocusChanged() {
    if (!_descFocus.hasFocus) _flushPersist();
  }

  void _onArgsFocusChanged() {
    if (!_argsFocus.hasFocus) _flushPersist();
  }

  void _schedulePersist() {
    _persistDebouncer(() {
      if (!mounted) return;
      _persistFromControllers();
    });
  }

  void _flushPersist() {
    _persistDebouncer.cancel();
    if (!mounted) return;
    _persistFromControllers();
  }

  void _persistFromControllers() {
    final description = _descCtl.text;
    final extraArgs = _argsCtl.text;
    if (description == widget.team.description &&
        extraArgs == widget.team.extraArgs) {
      return;
    }
    unawaited(
      widget.cubit.updateSelected(
        widget.team.copyWith(description: description, extraArgs: extraArgs),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final loopKey = widget.team.loop == null
        ? '__default__'
        : (widget.team.loop! ? 'true' : 'false');
    final showTeamCliRow = widget.team.teamMode != TeamMode.mixed;
    final catalogCli = showTeamCliRow
        ? catalogCliForTeam(context, widget.team.cli)
        : null;
    final showDelegateRow =
        catalogCli != null &&
        (AgentCatalogScope.of(
              context,
            ).capability<ProviderCapability>(catalogCli)?.supportsDelegate ??
            false);
    // Stop-hook/bus 仅 mixed 模式接线,故此开关只在 mixed 团队出现。
    final showForceWaitRow = widget.team.teamMode == TeamMode.mixed;
    final showTeamEffort = teamShowsEffortPicker(
      context,
      cli: widget.team.cli,
      placement: EffortPickerPlacement.team,
    );
    final teamEffort = widget.team.effortForCli(widget.team.cli);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCard.outlined(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TpPreferenceStack(
                  title: l10n.team.name,
                  body: Text(
                    key: AppKeys.teamNameField,
                    widget.team.name,
                    style: TpTextStyles.of(context).mdMedium,
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceStack(
                  title: l10n.team.description,
                  subtitle: l10n.team.descriptionHint,
                  body: Builder(
                    builder: (context) {
                      final bodyStyle = TpTextStyles.of(context).md;
                      return TpTextarea(
                        controller: _descCtl,
                        focusNode: _descFocus,
                        minHeight: tpTextareaHeightForLines(
                          bodyStyle,
                          lines: 3,
                        ),
                        maxHeight: tpTextareaHeightForLines(
                          bodyStyle,
                          lines: 8,
                        ),
                        decoration: const InputDecoration(),
                        onChanged: (_) => _schedulePersist(),
                      );
                    },
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceStack(
                  title: l10n.team.loop,
                  subtitle: l10n.team.loopSubtitle,
                  body: TpCompactSelect<String>(
                    value: loopKey,
                    entries: [
                      ('__default__', l10n.team.loopDefault),
                      ('true', l10n.team.loopTrue),
                      ('false', l10n.team.loopFalse),
                    ],
                    onChanged: (value) {
                      final key = value ?? '__default__';
                      final bool? next = key == '__default__'
                          ? null
                          : key == 'true';
                      widget.cubit.updateSelected(
                        widget.team.copyWith(loop: next, updateLoop: true),
                      );
                    },
                  ),
                  showDividerBelow: showTeamCliRow,
                ),
                if (showTeamCliRow)
                  TpPreferenceStack(
                    title: l10n.team.cliLabel,
                    subtitle: l10n.team.cliLockedSubtitle,
                    body: Row(
                      children: [
                        CliBrandIcon(
                          cli: widget.team.cli,
                          label: teamCliDisplayLabel(
                            context,
                            l10n,
                            widget.team.cli,
                          ),
                          size: 28,
                          borderRadius: 7,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            teamCliDisplayLabel(context, l10n, widget.team.cli),
                            style: TpTextStyles.of(context).md,
                          ),
                        ),
                      ],
                    ),
                    showDividerBelow: true,
                  ),
                TpPreferenceStack(
                  title: l10n.team.extraArgs,
                  subtitle: l10n.team.extraArgsHint,
                  body: TextField(
                    controller: _argsCtl,
                    focusNode: _argsFocus,
                    decoration: const InputDecoration(),
                    onChanged: (_) => _schedulePersist(),
                  ),
                  showDividerBelow:
                      showDelegateRow || showTeamEffort || showForceWaitRow,
                ),
                if (showTeamEffort)
                  TpPreferenceStack(
                    title: l10n.team.effortLevel,
                    subtitle: l10n.team.effortLevelSubtitle,
                    body: CliEffortPickerField(
                      cli: widget.team.cli,
                      value: teamEffort,
                      team: widget.team,
                      decoration: TpSelectDecorations.themed(context),
                      onChanged: (value) => widget.cubit.updateSelected(
                        widget.team.withEffortForCli(widget.team.cli, value),
                      ),
                    ),
                    showDividerBelow: true,
                  ),
                TeamDefaultPresetRow(
                  team: widget.team,
                  cubit: widget.cubit,
                  showDividerBelow: showDelegateRow || showForceWaitRow,
                ),
                if (showDelegateRow)
                  TpPreferenceRow(
                    title: l10n.team.leadDelegateOnlyTitle,
                    subtitle: l10n.team.leadDelegateOnlySubtitle,
                    trailing: Switch(
                      value: widget.team.forceTeamLeadDelegateMode,
                      onChanged: (value) => widget.cubit.updateSelected(
                        widget.team.copyWith(
                          forceTeamLeadDelegateMode: value,
                          updateForceTeamLeadDelegateMode: true,
                        ),
                      ),
                    ),
                    showDividerBelow: showForceWaitRow,
                  ),
                if (showForceWaitRow)
                  TpPreferenceRow(
                    title: l10n.team.memberLoopReadTitle,
                    subtitle: l10n.team.memberLoopReadSubtitle,
                    trailing: Switch(
                      value:
                          widget.team.memberLoopMode == MemberLoopMode.read,
                      onChanged: (value) => widget.cubit.updateSelected(
                        widget.team.copyWith(
                          memberLoopMode: value
                              ? MemberLoopMode.read
                              : MemberLoopMode.wait,
                        ),
                      ),
                    ),
                    showDividerBelow:
                        widget.team.memberLoopMode == MemberLoopMode.wait,
                  ),
                if (showForceWaitRow &&
                    widget.team.memberLoopMode == MemberLoopMode.wait)
                  TpPreferenceRow(
                    title: l10n.team.forceWaitBeforeStopTitle,
                    subtitle: l10n.team.forceWaitBeforeStopSubtitle,
                    trailing: Switch(
                      value: widget.team.forceWaitBeforeStop,
                      onChanged: (value) => widget.cubit.updateSelected(
                        widget.team.copyWith(
                          forceWaitBeforeStop: value,
                          updateForceWaitBeforeStop: true,
                        ),
                      ),
                    ),
                    showDividerBelow: false,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TeamConfigDangerZone(team: widget.team, cubit: widget.cubit),
        ],
      ),
    );
  }
}

/// Team default preset summary + configure entry (team settings surfaces).
class TeamDefaultPresetRow extends StatelessWidget {
  const TeamDefaultPresetRow({
    required this.team,
    required this.cubit,
    required this.showDividerBelow,
    super.key,
  });

  final TeamProfile team;
  final LaunchProfileCubit cubit;
  final bool showDividerBelow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final registry = AgentCatalogScope.of(context);
    final presets = context.watch<CliPresetsCubit>().state.presets;
    final currentTeam = context
        .watch<LaunchProfileCubit>()
        .state
        .teams
        .firstWhere((t) => t.id == team.id, orElse: () => team);
    final catalogCli = currentTeam.cli;
    final activePreset = currentTeam.activePresetId != null
        ? _findPreset(presets, currentTeam.activePresetId!)
        : null;
    final configured = teamLaunchDefaultsConfigured(
      team: currentTeam,
      presets: presets,
      catalogCli: catalogCli,
    );

    AppProviderConfig? selectedProvider;
    var hidesModelPicker = false;
    String configLine;
    AgentId displayCli = catalogCli;
    if (activePreset != null) {
      displayCli = activePreset.cli;
      final providers = context
          .watch<AppProviderCubit>()
          .state
          .providersFor(activePreset.cli)
          .toList(growable: false);
      final prov = activePreset.provider.trim();
      if (prov.isNotEmpty) {
        for (final p in providers) {
          if (p.id == prov) {
            selectedProvider = p;
            break;
          }
        }
      }
      hidesModelPicker = workspaceCliHidesModelPicker(
        registry,
        activePreset.cli,
        selectedProvider,
      );
      configLine = teamLaunchSummaryLine(
        l10n: l10n,
        team: currentTeam,
        body: teamPresetConfigLine(
          l10n: l10n,
          registry: registry,
          preset: activePreset,
          provider: selectedProvider,
          hidesModelPicker: hidesModelPicker,
        ),
      );
    } else {
      final providers = context
          .watch<AppProviderCubit>()
          .state
          .providersFor(catalogCli)
          .toList(growable: false);
      final prov = currentTeam.providerForCli(catalogCli);
      if (prov.isNotEmpty) {
        for (final p in providers) {
          if (p.id == prov) {
            selectedProvider = p;
            break;
          }
        }
      }
      hidesModelPicker = workspaceCliHidesModelPicker(
        registry,
        catalogCli,
        selectedProvider,
      );
      configLine = teamLaunchSummaryLine(
        l10n: l10n,
        team: currentTeam,
        body: teamCustomLaunchConfigLine(
          l10n: l10n,
          registry: registry,
          team: currentTeam,
          catalogCli: catalogCli,
          provider: selectedProvider,
          hidesModelPicker: hidesModelPicker,
        ),
      );
    }

    final catalogDef = registry.tryGet(displayCli);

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
                      cli: displayCli,
                      definition: catalogDef,
                      label: cliDisplayName(
                        catalogDef.id,
                        l10n,
                        registry: registry,
                      ),
                      size: 40,
                      borderRadius: 10,
                    )
                  : _TeamPresetIcon(),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            l10n.team.defaultPresetLabel,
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
                        l10n.team.defaultPresetSubtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: styles.smColored(cs.onSurfaceVariant),
                      ),
                    if (configured) ...[
                      const SizedBox(height: 2),
                      Text(
                        configLine,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: styles.smMediumColored(cs.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () => openTeamDefaultPresetConfigureDialog(
                  context,
                  team: currentTeam,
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

class _TeamPresetIcon extends StatelessWidget {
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
      child: Icon(Icons.layers_outlined, size: 22, color: cs.primary),
    );
  }
}

CliPreset? _findPreset(List<CliPreset> presets, String id) {
  for (final p in presets) {
    if (p.id == id) return p;
  }
  return null;
}

class TeamConfigDangerZone extends StatelessWidget {
  const TeamConfigDangerZone({
    super.key,
    required this.team,
    required this.cubit,
  });

  final TeamProfile team;
  final LaunchProfileCubit cubit;

  Future<void> _confirmDelete(BuildContext context) async {
    final confirmed = await confirmDeleteTeam(context, team.name);
    if (confirmed) {
      await cubit.deleteTeam(team.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final errorColor = Theme.of(context).colorScheme.error;
    return TpCard.outlined(
      child: TpPreferenceStack(
        title: l10n.dangerZone,
        subtitle: l10n.delete.teamSubtitle,
        body: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: AppKeys.deleteButton,
            onPressed: () => _confirmDelete(context),
            icon: Icon(
              Icons.delete_outline,
              size: context.tpIconSizes.md,
              color: errorColor,
            ),
            label: Text(
              l10n.delete.team,
              style: TpTextStyles.of(context).mdColored(errorColor),
            ),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: errorColor.withValues(alpha: 0.4)),
            ),
          ),
        ),
        showDividerBelow: false,
      ),
    );
  }
}
