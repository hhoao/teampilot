import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../cubits/app_provider_cubit.dart';
import '../../../../cubits/cli_presets_cubit.dart';
import '../../../../l10n/l10n_extensions.dart';
import '../../../../models/app_provider_config.dart';
import '../../../../models/cli_preset.dart';
import '../../../../models/team_config.dart';
import 'cli_preset_provider_navigation.dart';
import '../../../../services/cli/registry/cli_display_name.dart';
import '../../../../services/cli/registry/cli_tool_registry_scope.dart';
import '../../../../widgets/app_provider/brand_dropdown_rows.dart';
import '../../../../widgets/app_provider/cli_effort_picker_field.dart';
import '../../../../widgets/app_provider/provider_model_picker_field.dart';
import 'workspace_cli_config_helpers.dart';
import 'workspace_cli_effort_helpers.dart';
import 'package:shared_ui/shared_ui.dart';

class CliPresetEditDialog extends StatefulWidget {
  const CliPresetEditDialog({
    this.existing,
    this.lockCli,
    this.draft,
    super.key,
  });

  /// If non-null, editing an existing preset.
  final CliPreset? existing;

  /// Prefill-only four-tuple (save-as-preset); ignored when [existing] != null.
  final CliPreset? draft;

  /// When non-null, the CLI dropdown is disabled and forced to this value.
  /// Used in native mode to lock presets to the team CLI.
  final AgentIdentityRef? lockCli;

  bool get isEditing => existing != null;

  @override
  State<CliPresetEditDialog> createState() => _CliPresetEditDialogState();
}

class _CliPresetEditDialogState extends State<CliPresetEditDialog> {
  final _formKey = GlobalKey<TpFormState>();
  late final TextEditingController _nameCtl;
  late AgentIdentityRef _cli;
  late String _providerId;
  late String _modelId;
  late String _effortId;

  @override
  void initState() {
    super.initState();
    final p = widget.existing ?? widget.draft;
    _nameCtl = TextEditingController(text: p?.name ?? '');
    _cli = widget.lockCli ?? (p == null ? kDefaultCli : p.cli);
    _providerId = p?.provider ?? '';
    _modelId = p?.model ?? '';
    _effortId = p?.effort ?? '';
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    super.dispose();
  }

  AppProviderConfig? _selectedProvider(Iterable<AppProviderConfig> providers) {
    for (final p in providers) {
      if (p.id == _providerId) return p;
    }
    return null;
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final name = _nameCtl.text.trim();
    final providerId = _providerId.trim();

    final cubit = context.read<CliPresetsCubit>();
    if (widget.isEditing) {
      await cubit.updatePreset(
        id: widget.existing!.id,
        name: name,
        cli: _cli,
        provider: providerId,
        model: _modelId,
        effort: _effortId,
      );
    } else {
      await cubit.addPreset(
        name: name,
        cli: _cli,
        provider: providerId,
        model: _modelId,
        effort: _effortId,
      );
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _openProviderConfig(BuildContext context) {
    openCliPresetProviderConfig(context, cli: _cli, dialogPops: 2);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final registry = CliToolRegistryScope.of(context);
    final dropdownDeco = TpSelectDecorations.themed(context);
    final providers = context
        .watch<AppProviderCubit>()
        .state
        .providersFor(_cli.agentId)
        .toList(growable: false);
    final selectedProvider = _selectedProvider(providers);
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

    return TpDialog(
      maxWidth: 640,
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      child: TpDialogPinnedLayout(
        header: TpDialogHeader(
          title: widget.isEditing
              ? l10n.workspace.cliEditPresetTitle
              : l10n.workspace.cliAddPresetTitle,
        ),
        body: TpForm(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TpPreferenceStack(
                title: l10n.workspace.cliPresetNameLabel,
                body: TpInputFormField(
                  key: const Key('preset-name-field'),
                  controller: _nameCtl,
                  autofocus: !widget.isEditing,
                  validator: (value) => (value == null || value.trim().isEmpty)
                      ? l10n.formFieldRequired
                      : null,
                ),
                showDividerBelow: true,
              ),
              TpPreferenceRow(
                title: l10n.team.cliLabel,
                trailing: TpSelect<String>(
                  key: const Key('preset-cli-select'),
                  items: [for (final def in registry.launchable) def.id.value],
                  initialItem: _cli.value,
                  decoration: dropdownDeco,
                  enabled: widget.lockCli == null && !widget.isEditing,
                  onChanged: (value) {
                    if (value == null ||
                        widget.lockCli != null ||
                        widget.isEditing) {
                      return;
                    }
                    setState(() {
                      _cli = AgentId(value);
                      _providerId = '';
                      _modelId = '';
                      _effortId = '';
                    });
                  },
                  itemLabel: (value) {
                    final def = registry.tryGet(AgentId(value));
                    return def == null ? value : cliDisplayName(def, l10n);
                  },
                  itemBuilder: (context, value) => cliDropdownRow(
                    context,
                    cli: AgentId(value),
                    label: cliDisplayName(
                      registry.tryGet(AgentId(value))!,
                      l10n,
                    ),
                    registry: registry,
                  ),
                ),
                showDividerBelow: true,
              ),
              TpPreferenceRow(
                title: l10n.provider.provider,
                trailing: TpSelectFormField<String>(
                  key: ValueKey('preset-provider-form-$_cli'),
                  id: 'provider',
                  items: providers.map((p) => p.id).toList()..sort(),
                  initialValue: _providerId.isEmpty ? null : _providerId,
                  hintText: l10n.selectProvider,
                  onEmptyTap: () => _openProviderConfig(context),
                  validator: (value) => (value == null || value.trim().isEmpty)
                      ? l10n.selectProvider
                      : null,
                  onChanged: (value) {
                    setState(() {
                      _providerId = value ?? '';
                      _modelId = '';
                      _effortId = '';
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
                    labelFor: (value) {
                      for (final p in providers) {
                        if (p.id == value) return p.name;
                      }
                      return value;
                    },
                  ),
                ),
                showDividerBelow: hideModelPicker || showEffortPicker,
              ),
              if (!hideModelPicker)
                TpPreferenceRow(
                  title: l10n.model,
                  trailing: ProviderModelPickerField(
                    key: ValueKey('preset-model-$_providerId-$_modelId'),
                    cli: _cli,
                    providerId: _providerId,
                    provider: selectedProvider,
                    value: _modelId,
                    hintText: l10n.selectModel,
                    decoration: dropdownDeco,
                    onChanged: (value) => setState(() {
                      _modelId = value.trim();
                      if (!workspaceCliShowsEffortPicker(
                        registry: registry,
                        cli: _cli,
                        provider: selectedProvider,
                        model: _modelId,
                      )) {
                        _effortId = '';
                      }
                    }),
                  ),
                  showDividerBelow: showEffortPicker,
                ),
              if (showEffortPicker)
                TpPreferenceRow(
                  title: l10n.workspace.cliEffortLevel,
                  subtitle: l10n.workspace.cliEffortLevelSubtitle,
                  trailing: CliEffortPickerField(
                    key: ValueKey(
                      'preset-effort-$_providerId-$_modelId-$_effortId',
                    ),
                    cli: _cli,
                    value: _effortId,
                    provider: selectedProvider,
                    model: _modelId,
                    allowInherit: true,
                    inheritLabel: l10n.workspace.cliEffortInheritHint,
                    decoration: dropdownDeco,
                    onChanged: (value) =>
                        setState(() => _effortId = value.trim()),
                  ),
                  showDividerBelow: false,
                ),
            ],
          ),
        ),
        footer: TpDialogActions(
          children: [
            TextButton(
              onPressed: () => _openProviderConfig(context),
              child: Text(l10n.workspace.cliProviderConfig),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.cancel),
            ),
            FilledButton(onPressed: _save, child: Text(l10n.save)),
          ],
        ),
      ),
    );
  }
}
