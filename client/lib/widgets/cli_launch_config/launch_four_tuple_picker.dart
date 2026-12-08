import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/app_provider_cubit.dart';
import '../../cubits/cli_presets_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../pages/home_workspace/workspace/config/cli_preset_edit_dialog.dart';
import '../../pages/home_workspace/workspace/config/cli_presets_manage_dialog.dart';
import '../../services/cli/preset_resolver.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../utils/ui/format_tokens.dart';
import '../cli/cli_brand_icon.dart';
import '../compose/compose_model_preset_chip.dart';
import '../compose/context_window_edit_dialog.dart';
import '../compose/simple_custom_launch_dialog.dart';

SimpleLaunchFourTuple? tupleFromCascadeSelection({
  required Object? value,
  required List<CliPreset> presets,
}) {
  if (value is String && value.isNotEmpty) {
    for (final preset in presets) {
      if (preset.id == value) {
        return SimpleLaunchFourTuple(
          cli: preset.cli,
          providerId: preset.provider,
          modelId: preset.model,
          effort: preset.effort,
        );
      }
    }
  }
  return decodeComposeCascadeValue(value);
}

class LaunchFourTuplePicker extends StatefulWidget {
  const LaunchFourTuplePicker({
    required this.value,
    required this.cliItems,
    required this.presets,
    required this.onChanged,
    this.showManagePresets = true,
    this.showSavePreset = false,
    this.emptyLabel,
    super.key,
  });

  final SimpleLaunchFourTuple? value;
  final List<AgentId> cliItems;
  final List<CliPreset> presets;
  final ValueChanged<SimpleLaunchFourTuple> onChanged;
  final bool showManagePresets;
  final bool showSavePreset;
  final String? emptyLabel;

  @override
  State<LaunchFourTuplePicker> createState() => _LaunchFourTuplePickerState();
}

class _LaunchFourTuplePickerState extends State<LaunchFourTuplePicker> {
  CascadeCatalogListenable? _catalog;
  AgentCapabilityCatalog? _registry;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = AgentCatalogScope.of(context);
    if (!identical(registry, _registry)) {
      _catalog?.dispose();
      _registry = registry;
      _catalog = CascadeCatalogListenable(registry: registry);
    }
    _catalog!.attach(widget.cliItems);
  }

  @override
  void didUpdateWidget(covariant LaunchFourTuplePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    _catalog?.attach(widget.cliItems);
  }

  @override
  void dispose() {
    _catalog?.dispose();
    super.dispose();
  }

  Future<void> _onSelected(
    Object? value,
    List<CliPreset> availablePresets,
  ) async {
    // The refresh row acts through the menu builder's onAction, not a
    // selection; ignore its sentinel explicitly instead of relying on it
    // decoding to null.
    if (value is CascadeModelRefreshRequest) return;
    final tuple = tupleFromCascadeSelection(
      value: value,
      presets: availablePresets,
    );
    if (tuple != null) {
      if (value is String && value.isNotEmpty) {
        try {
          unawaited(context.read<CliPresetsCubit>().markPresetUsed(value));
        } on ProviderNotFoundException {
          // Picker can be mounted in tests / surfaces without presets cubit.
        }
      }
      widget.onChanged(tuple);
      return;
    }
    if (value is CascadeCustomModelRequest) {
      final modelId = await showComposeCustomModelIdDialog(
        context,
        title: context.l10n.compose.cascadeCustomModelIdTitle,
        confirmLabel: context.l10n.confirm,
        initial: widget.value?.modelId ?? '',
      );
      if (!mounted || modelId == null || modelId.isEmpty) return;
      widget.onChanged(
        SimpleLaunchFourTuple(
          cli: value.cli,
          providerId: value.providerId,
          namespace: value.namespace,
          modelId: composeCustomModelRef(value.namespace, modelId),
          effort: widget.value?.effort ?? '',
        ),
      );
      return;
    }
    if (value is CascadeContextWindowEditRequest) {
      await showComposeContextWindowEditor(context, request: value);
      return;
    }
    if (value == ComposeModelPresetChipAction.manage) {
      await showDialog<void>(
        context: context,
        builder: (_) => const CliPresetsManageDialog(),
      );
      return;
    }
    if (value == ComposeModelPresetChipAction.savePreset) {
      final current = widget.value;
      if (current == null) return;
      await showDialog<void>(
        context: context,
        builder: (_) => CliPresetEditDialog(
          draft: CliPreset(
            id: '',
            name: '',
            cli: current.cli,
            provider: current.providerId,
            model: current.modelId,
            effort: current.effort,
            createdAt: 0,
            updatedAt: 0,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    if (catalog == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: catalog,
      builder: (context, _) => _buildPicker(context),
    );
  }

  Widget _buildPicker(BuildContext context) {
    final l10n = context.l10n;
    final registry = _registry!;
    final allowedCliValues = {for (final cli in widget.cliItems) cli.value};
    final availablePresets = presetsByRecentUse(
      widget.presets
          .where((preset) => allowedCliValues.contains(preset.cli.value))
          .toList(growable: false),
    );
    final providerState = context.watch<AppProviderCubit>().state;
    final groups = resolveComposeCascadeCliGroups(
      registry: registry,
      providersByCli: {
        for (final cli in widget.cliItems)
          cli: providerState.providersFor(cli).toList(growable: false),
      },
      cliItems: widget.cliItems,
      catalogLoads: _catalog,
    );
    final emptyLabel = widget.emptyLabel ?? l10n.workspace.chatLandingUsePreset;
    final label = simpleLaunchChipLabel(
      presetName: null,
      cli: widget.value?.cli,
      provider: widget.value?.providerId,
      model: providerModelLabel(
        widget.value?.cli == null
            ? null
            : registry.capability<ProviderCapability>(widget.value!.cli),
        providerId: widget.value?.providerId ?? '',
        modelId: widget.value?.modelId ?? '',
      ),
      emptyLabel: emptyLabel,
    );
    final iconCli =
        widget.value?.cli ??
        (widget.cliItems.isEmpty ? kDefaultAgentId : widget.cliItems.first);
    final specs = buildComposeModelCascadeMenuSpecs(
      presets: availablePresets,
      selectedPresetId: null,
      emptyHintLabel: l10n.workspace.cliPresetsEmptyHint,
      emptyProvidersLabel: l10n.compose.cascadeNoProviders,
      presetsLabel: l10n.compose.cascadePresets,
      defaultEffortLabel: l10n.compose.cascadeDefaultEffort,
      customModelIdLabel: l10n.compose.cascadeCustomModelId,
      noModelsLabel: l10n.compose.cascadeNoModels,
      modelsLoadingLabel: l10n.compose.cascadeModelsLoading,
      refreshModelsLabel: l10n.compose.cascadeRefreshModels,
      savePresetLabel: l10n.compose.cascadeSavePreset,
      managePresetsLabel: l10n.workspace.cliAddPresetTitle,
      cliGroups: groups,
      groupByCli: widget.cliItems.length > 1,
      catalogLoads: _catalog,
      modelLabel: (cli, providerId, modelId) => providerModelLabel(
        registry.capability<ProviderCapability>(cli),
        providerId: providerId,
        modelId: modelId,
      ),
      modelTooltip: (cli, providerId, modelId) => providerModelDescription(
        registry.capability<ProviderCapability>(cli),
        providerId: providerId,
        modelId: modelId,
      ),
      modelCreditLabel: (cli, providerId, modelId) =>
          providerModelCreditMultiplier(
            registry.capability<ProviderCapability>(cli),
            providerId: providerId,
            modelId: modelId,
          ),
      contextWindowLabel: (tokens) =>
          l10n.modelContextWindowShort(tokens: compactTokenCount(tokens)),
      reportedContextWindow: (cli, providerId, modelId) =>
          providerReportedContextWindow(
            registry.capability<ProviderCapability>(cli),
            providerId: providerId,
            modelId: modelId,
          ),
      contextWindowEditLabel: l10n.modelContextWindowEdit,
      contextWindowDefaultLabel: l10n.modelContextWindowDefault,
      showSavePreset: widget.showSavePreset,
      showManagePresets: widget.showManagePresets,
      onModelsOpened: (cli, providerId, provider) => refreshComposeCascadeCatalog(
        context,
        cli: cli,
        providerId: providerId,
        provider: provider,
      ),
      onRefreshModels: (cli, providerId, provider) =>
          refreshComposeCascadeCatalog(
            context,
            cli: cli,
            providerId: providerId,
            provider: provider,
            forceRefresh: true,
          ),
    );
    final cs = Theme.of(context).colorScheme;

    return TpActionMenuButton(
      minWidth: 120,
      specs: specs,
      onSelected: (value) => unawaited(_onSelected(value, availablePresets)),
      triggerBuilder: (context, controller) => TpHover(
        backgroundColor: Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        onTap: controller.isOpen ? controller.close : controller.open,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CliBrandIcon(
                cli: iconCli,
                size: 20,
                borderRadius: 4,
                showBorder: false,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TpTextStyles.of(context).mdColored(cs.onSurface),
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.arrow_drop_down, size: 18, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
