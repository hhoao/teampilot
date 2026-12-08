import 'package:teampilot_common/agent_id.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/session_preferences_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../utils/logging/logger_utils.dart';
import '../../utils/ui/format_tokens.dart';
import '../cli/cli_brand_icon.dart';

/// Fixed max-height applied to the scrollable presets group in the cascade
/// menu so a long preset list doesn't push provider/actions out of view.
const double kComposeCascadePresetsMaxHeight = 320;

/// Sentinel values for optional model chip menu rows.
enum ComposeModelPresetChipAction { manage, savePreset, configureProviders }

sealed class CascadeSelection {
  final AgentId cli;

  /// Provider catalog row id (what the session/preset persists as `provider`).
  final String providerId;

  /// Upstream model namespace the leaf was picked under, when the provider
  /// splits its catalog into layers (OpenCode Zen / Go). Empty for CLIs whose
  /// agent model ids are bare.
  final String namespace;
  const CascadeSelection({
    required this.cli,
    required this.providerId,
    this.namespace = '',
  });
}

final class CascadeModelPick extends CascadeSelection {
  // Direct model-row pick: effort stays empty (identical to today's modal submit).
  final String modelId;
  const CascadeModelPick({
    required super.cli,
    required super.providerId,
    required this.modelId,
    super.namespace,
  });
}

final class CascadeEffortPick extends CascadeSelection {
  final String modelId;
  final String effort;
  const CascadeEffortPick({
    required super.cli,
    required super.providerId,
    required this.modelId,
    required this.effort,
    super.namespace,
  });
}

final class CascadeCustomModelRequest extends CascadeSelection {
  const CascadeCustomModelRequest({
    required super.cli,
    required super.providerId,
    super.namespace,
  });
}

/// Asks the menu to force-refresh one provider's model catalog in place.
final class CascadeModelRefreshRequest extends CascadeSelection {
  const CascadeModelRefreshRequest({
    required super.cli,
    required super.providerId,
  });
}

/// Requests the per-model context-window editor for one catalog model.
final class CascadeContextWindowEditRequest extends CascadeSelection {
  const CascadeContextWindowEditRequest({
    required super.cli,
    required super.providerId,
    required this.modelId,
    super.namespace,
  });

  final String modelId;
}

/// Picks a concrete context window for one catalog model (`null` = clear, so
/// the model default applies again).
final class CascadeContextWindowPick extends CascadeSelection {
  const CascadeContextWindowPick({
    required super.cli,
    required super.providerId,
    required this.modelId,
    required this.tokens,
    super.namespace,
  });

  final String modelId;
  final int? tokens;
}

/// One labeled bucket inside a provider submenu (e.g. OpenCode `opencode-go`).
///
/// The label is the upstream namespace itself, so the submenu shows exactly the
/// prefix that ends up in `model: "<namespace>/<model>"`.
class ComposeCascadeModelGroup {
  final String namespace;
  final List<String> models;
  const ComposeCascadeModelGroup({
    required this.namespace,
    required this.models,
  });
}

class ComposeCascadeProvider {
  final String id;
  final String name;
  final bool supportsCustomModelEntry;
  final List<String> models;

  /// Non-empty ⇒ render one extra menu level, one submenu per group.
  final List<ComposeCascadeModelGroup> groups;
  final AppProviderConfig config;
  final Map<String, List<String>>
  effortByModel; // value empty ⇒ model is a leaf

  /// True while the CLI model command is running and [models] may still be
  /// empty. The menu shows a spinner instead of the empty-catalog row.
  final bool catalogLoading;

  /// True when the provider's CLI can refresh its live model catalog, so the
  /// menu may offer a manual refresh.
  final bool refreshable;

  /// Identity of the catalog this row reads; rows sharing it refresh together.
  /// Defaults to [id] when the capability does not declare one.
  final String? sourceKey;

  String get catalogSourceKey => sourceKey ?? id;
  const ComposeCascadeProvider({
    required this.id,
    required this.name,
    required this.supportsCustomModelEntry,
    required this.models,
    required this.config,
    required this.effortByModel,
    this.groups = const [],
    this.catalogLoading = false,
    this.refreshable = false,
    this.sourceKey,
  });
}

/// Disabled cascade row shown while `model list` is still running.
final class CascadeModelCatalogLoading {
  const CascadeModelCatalogLoading();
}

/// Small progress indicator for [CascadeModelCatalogLoading].
class ComposeCascadeCatalogSpinner extends StatelessWidget {
  const ComposeCascadeCatalogSpinner({super.key});

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
}

class ComposeCascadeCliGroup {
  final AgentId cli;
  final List<ComposeCascadeProvider> providers;
  const ComposeCascadeCliGroup({required this.cli, required this.providers});
}

/// Aggregates the `catalogUpdates` listenables of the involved CLIs' provider
/// capabilities so open cascade menus rebuild when a live catalog refresh
/// lands.
final class CascadeCatalogListenable extends ChangeNotifier {
  CascadeCatalogListenable({required AgentCapabilityCatalog registry})
    : _registry = registry;

  final AgentCapabilityCatalog _registry;
  final Set<ProviderCapability> _capabilities = <ProviderCapability>{};

  /// In-flight refresh count per `(cli, providerId)`. A count (not a set) so
  /// overlapping refreshes for the same provider keep the row loading until the
  /// last one settles.
  final Map<String, int> _loading = <String, int>{};
  bool _disposed = false;

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  bool isLoading(AgentId cli, String providerId) =>
      isLoadingSource(cli, providerId);

  bool isLoadingSource(AgentId cli, String sourceKey) =>
      _loading.containsKey(_loadKey(cli, sourceKey));

  Future<void> trackLoading(
    AgentId cli,
    String providerId,
    Future<void> future,
  ) => trackLoadingSource(cli, providerId, future);

  Future<void> trackLoadingSource(
    AgentId cli,
    String sourceKey,
    Future<void> future,
  ) async {
    final key = _loadKey(cli, sourceKey);
    final depth = _loading[key] ?? 0;
    _loading[key] = depth + 1;
    if (depth == 0) _notify();
    try {
      await future;
    } finally {
      final remaining = (_loading[key] ?? 1) - 1;
      if (remaining > 0) {
        _loading[key] = remaining;
      } else {
        _loading.remove(key);
        _notify();
      }
    }
  }

  static String _loadKey(AgentId cli, String sourceKey) =>
      '${cli.value}\u0000${sourceKey.trim()}';

  void attach(Iterable<AgentId> clis) {
    detach();
    for (final cli in clis) {
      final capability = _registry.capability<ProviderCapability>(cli);
      if (capability == null || !_capabilities.add(capability)) continue;
      capability.catalogUpdates.addListener(notifyListeners);
    }
  }

  void detach() {
    for (final capability in _capabilities) {
      capability.catalogUpdates.removeListener(notifyListeners);
    }
    _capabilities.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    detach();
    super.dispose();
  }
}

/// Builds the provider → model cascade for the compose menu.
///
/// [liveModelsByNamespace] — when an ACP seat is open, the agent's advertised
/// model ids grouped by their namespace prefix (bare ids under `''`). It is the
/// authoritative list for that seat: the catalog may offer ids the running
/// agent does not serve, and picking one only fails on the next turn.
List<ComposeCascadeCliGroup> resolveComposeCascadeCliGroups({
  required AgentCapabilityCatalog registry,
  required Map<AgentId, List<AppProviderConfig>> providersByCli,
  required List<AgentId> cliItems,
  Map<String, List<String>> liveModelsByNamespace = const {},
  CascadeCatalogListenable? catalogLoads,
}) {
  final groups = <ComposeCascadeCliGroup>[];
  for (final cli in cliItems) {
    final capability = registry.capability<ProviderCapability>(cli);
    if (capability == null) continue;
    final providers = [...providersByCli[cli] ?? const <AppProviderConfig>[]]
      ..sort((a, b) {
        final byCategory = a.category.index.compareTo(b.category.index);
        if (byCategory != 0) return byCategory;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    if (providers.isEmpty) continue;
    final cascadeProviders = <ComposeCascadeProvider>[];
    for (final p in providers) {
      final mode = capability.pickerMode(p);
      final catalogModels = mode == ProviderModelPickerMode.hidden
          ? const <String>[]
          : capability.modelCandidates(
              provider: p,
              providerId: p.id,
              currentModel: '',
            );
      final catalogGroups = mode == ProviderModelPickerMode.hidden
          ? const <ComposeCascadeModelGroup>[]
          : [
              for (final group in capability.modelGroups(
                provider: p,
                currentModel: '',
              ))
                ComposeCascadeModelGroup(
                  namespace: group.namespace,
                  models: group.models,
                ),
            ];
      final (models, groups_) = _applyLiveModels(
        provider: p,
        catalogModels: catalogModels,
        catalogGroups: catalogGroups,
        live: liveModelsByNamespace,
      );
      final sourceKey = capability.modelCatalogSourceKey(
        provider: p,
        providerId: p.id,
      );
      cascadeProviders.add(
        ComposeCascadeProvider(
          id: p.id,
          name: p.name,
          supportsCustomModelEntry:
              mode == ProviderModelPickerMode.catalogWithCustomEntry,
          models: models,
          config: p,
          effortByModel: {
            for (final m in models)
              m: capability.isApplicable(model: m)
                  ? capability.effortCandidates(model: m, provider: p)
                  : const <String>[],
          },
          groups: groups_,
          refreshable: capability is RefreshableProviderModelCapability,
          sourceKey: sourceKey,
          catalogLoading:
              (catalogLoads?.isLoadingSource(cli, sourceKey) ?? false) ||
              (capability is ModelCatalogLoadingCapability
                  ? (capability as ModelCatalogLoadingCapability)
                        .isModelCatalogLoading(p.id)
                  : false),
        ),
      );
    }
    groups.add(ComposeCascadeCliGroup(cli: cli, providers: cascadeProviders));
  }
  return groups;
}

/// Replaces catalog models with the open ACP seat's advertised ids when
/// available, so the launch picker cannot offer a model the agent would reject.
(List<String>, List<ComposeCascadeModelGroup>) _applyLiveModels({
  required AppProviderConfig provider,
  required List<String> catalogModels,
  required List<ComposeCascadeModelGroup> catalogGroups,
  required Map<String, List<String>> live,
}) {
  if (live.isEmpty) return (catalogModels, catalogGroups);
  if (catalogGroups.isNotEmpty) {
    final groupModels = <String>[];
    final groups = <ComposeCascadeModelGroup>[];
    for (final group in catalogGroups) {
      final models = live[group.namespace];
      if (models == null || models.isEmpty) continue;
      groups.add(
        ComposeCascadeModelGroup(namespace: group.namespace, models: models),
      );
      groupModels.addAll(models);
    }
    return (groupModels, groups);
  }
  // Without a bundled catalog the live namespaces are the only grouping
  // source; a single provider-id key keeps the flat list.
  final groupLive = live.length > 1 || !live.containsKey(provider.id);
  final namespaced = [
    for (final entry in live.entries)
      if (groupLive && entry.key.isNotEmpty && entry.value.isNotEmpty)
        ComposeCascadeModelGroup(namespace: entry.key, models: entry.value),
  ];
  if (namespaced.isNotEmpty) {
    return ([for (final group in namespaced) ...group.models], namespaced);
  }
  final flat =
      live[provider.id] ??
      live[''] ??
      [for (final models in live.values) ...models];
  return (flat, catalogGroups);
}

Future<void> refreshComposeCascadeCatalog(
  BuildContext context, {
  required AgentId cli,
  required String providerId,
  required AppProviderConfig? provider,
  bool forceRefresh = false,
}) async {
  final registry = AgentCatalogScope.of(context);
  final capability = registry.capability<ProviderCapability>(cli);
  if (capability is! RefreshableProviderModelCapability) return;
  SessionPreferencesCubit? prefs;
  try {
    prefs = context.read<SessionPreferencesCubit>();
  } on ProviderNotFoundException {
    prefs = null;
  }
  try {
    await capability.refreshModelCatalog(
      providerId: providerId,
      provider: provider,
      executable: prefs?.resolveExecutable(cli),
      forceRefresh: forceRefresh,
    );
  } on Object catch (error) {
    AppLogger.instance.d(
      'Compose cascade model catalog refresh failed for $providerId: $error',
    );
  }
}

/// Decodes a cascade menu value into a concrete launch four-tuple request.
/// Returns null when [value] needs dialog interaction first (custom model id)
/// or is a pure action (manage/save-preset handled by callers).
SimpleLaunchFourTuple? decodeComposeCascadeValue(Object? value) {
  if (value is CascadeEffortPick) {
    return SimpleLaunchFourTuple(
      cli: value.cli,
      providerId: value.providerId,
      namespace: value.namespace,
      modelId: value.modelId,
      effort: value.effort,
    );
  }
  if (value is CascadeModelPick) {
    return SimpleLaunchFourTuple(
      cli: value.cli,
      providerId: value.providerId,
      namespace: value.namespace,
      modelId: value.modelId,
      effort: '',
    );
  }
  return null;
}

/// Returns a copy of [config] with [modelId]'s context window set to [tokens].
/// Null (or a non-positive value) removes the key so the model default applies.
///
/// Model rows are keyed by a stable entry id that can differ from the served
/// model id, so the row is located by key first, then by its `model` field.
Map<String, Object?> configWithModelContextWindow(
  Map<String, Object?> config,
  String modelId,
  int? tokens,
) {
  final models = <String, Object?>{
    ...((config['models'] as Map?)?.cast<String, Object?>() ??
        const <String, Object?>{}),
  };
  var key = modelId;
  if (!models.containsKey(key)) {
    for (final entry in models.entries) {
      final value = entry.value;
      if (value is Map &&
          (value['model']?.toString() ?? '').trim() == modelId.trim()) {
        key = entry.key.toString();
        break;
      }
    }
  }
  final row = <String, Object?>{
    ...((models[key] as Map?)?.cast<String, Object?>() ??
        <String, Object?>{'name': modelId, 'model': modelId, 'enabled': true}),
  };
  if (tokens == null || tokens <= 0) {
    row.remove('contextWindow');
  } else {
    row['contextWindow'] = tokens;
  }
  models[key] = row;
  return {...config, 'models': models};
}

class SimpleLaunchFourTuple {
  final AgentId cli;
  final String providerId;
  final String namespace;
  final String modelId;
  final String effort;
  const SimpleLaunchFourTuple({
    required this.cli,
    required this.providerId,
    required this.modelId,
    required this.effort,
    this.namespace = '',
  });
}

/// Model ref for a custom id typed under [namespace].
///
/// Catalog ids stay bare (the launch resolves their namespace from the provider
/// + catalog); a custom id has no catalog entry, so the picked namespace is
/// prefixed to keep it self-describing. An id that already contains `/` is left
/// alone — it is either already qualified or belongs to another namespace.
String composeCustomModelRef(String namespace, String modelId) {
  final ns = namespace.trim();
  final id = modelId.trim();
  if (ns.isEmpty || id.isEmpty || id.contains('/')) return id;
  return '$ns/$id';
}

/// Common context-window presets offered by the standalone window selector.
const List<int> kComposeContextWindowPresets = [
  128000,
  200000,
  300000,
  1000000,
];

/// Effort options for the standalone effort selector (empty ⇒ hide it).
List<TpActionMenuSpec> buildComposeEffortSpecs({
  required AgentId cli,
  required String providerId,
  required String modelId,
  required List<String> efforts,
  required String selectedEffort,
  required String defaultLabel,
}) {
  final selected = selectedEffort.trim();
  return [
    TpActionMenuSpec.item(
      value: CascadeModelPick(
        cli: cli,
        providerId: providerId,
        modelId: modelId,
      ),
      label: defaultLabel,
      selected: selected.isEmpty,
    ),
    for (final effort in efforts)
      TpActionMenuSpec.item(
        value: CascadeEffortPick(
          cli: cli,
          providerId: providerId,
          modelId: modelId,
          effort: effort,
        ),
        label: effort,
        selected: selected == effort,
      ),
  ];
}

/// Context-window options for the standalone window selector.
List<TpActionMenuSpec> buildComposeContextWindowSpecs({
  required AgentId cli,
  required String providerId,
  required String modelId,
  required int? currentWindow,
  required String defaultLabel,
  required String customLabel,
  required String Function(int tokens) formatTokens,
}) {
  return [
    TpActionMenuSpec.item(
      value: CascadeContextWindowPick(
        cli: cli,
        providerId: providerId,
        modelId: modelId,
        tokens: null,
      ),
      label: defaultLabel,
      selected: currentWindow == null,
    ),
    for (final tokens in kComposeContextWindowPresets)
      TpActionMenuSpec.item(
        value: CascadeContextWindowPick(
          cli: cli,
          providerId: providerId,
          modelId: modelId,
          tokens: tokens,
        ),
        label: formatTokens(tokens),
        selected: currentWindow == tokens,
      ),
    const TpActionMenuSpec.divider(),
    TpActionMenuSpec.item(
      value: CascadeContextWindowEditRequest(
        cli: cli,
        providerId: providerId,
        modelId: modelId,
      ),
      label: customLabel,
    ),
  ];
}

List<TpActionMenuSpec> buildComposeModelCascadeMenuSpecs({
  required List<CliPreset> presets,
  required String? selectedPresetId,
  required String emptyHintLabel,
  required String emptyProvidersLabel,
  required String presetsLabel,
  required String defaultEffortLabel,
  required String customModelIdLabel,
  required String noModelsLabel,
  String modelsLoadingLabel = 'Loading models…',
  String refreshModelsLabel = 'Refresh models',
  required String savePresetLabel,
  required String managePresetsLabel,
  String? providerConfigLabel,
  required List<ComposeCascadeCliGroup> cliGroups,
  required bool groupByCli,
  CascadeCatalogListenable? catalogLoads,
  Future<void> Function(
    AgentId cli,
    String providerId,
    AppProviderConfig config,
  )?
  onModelsOpened,
  Future<void> Function(
    AgentId cli,
    String providerId,
    AppProviderConfig config,
  )?
  onRefreshModels,

  /// Optional friendly label for a model id; ids stay the persisted value.
  String Function(AgentId cli, String providerId, String modelId)? modelLabel,

  /// Optional hover text (capabilities / credit multiplier).
  String? Function(AgentId cli, String providerId, String modelId)?
  modelTooltip,

  /// Optional structured credit multiplier, rendered at the row's trailing
  /// edge as small text.
  String? Function(AgentId cli, String providerId, String modelId)?
  modelCreditLabel,

  /// Formats a per-model context window into the muted row suffix.
  /// Null leaves windows out of the menu entirely.
  String? Function(int tokens)? contextWindowLabel,

  /// Window the agent itself reported for a model, used as a read-only row
  /// suffix when the provider config has no explicit override. Null for
  /// agents that report none.
  int? Function(AgentId cli, String providerId, String modelId)?
  reportedContextWindow,

  /// Non-null adds a per-model context-window editor submenu for CLIs that
  /// support it. Showing the edit affordance is opt-in per surface.
  String? contextWindowEditLabel,

  /// Shown for models with no configured window (model default).
  String? contextWindowDefaultLabel,

  /// When false, model rows are leaves: effort is picked from the separate
  /// effort selector instead of a nested submenu.
  bool showEffortLevels = true,
  bool showSavePreset = true,
  bool showManagePresets = true,
}) {
  String? contextWindowValueLabel(ComposeCascadeProvider p, String model) {
    final window = resolveModelContextWindow(
      p.config,
      model: model,
      entryId: model,
    );
    if (window == null) return contextWindowDefaultLabel;
    return contextWindowLabel?.call(window) ?? compactTokenCount(window);
  }

  /// Model rows for one provider, optionally one upstream namespace.
  ///
  /// The pick reports the provider **row id** (what the session/preset stores)
  /// and the namespace separately, so a provider switch is not confused with a
  /// namespace switch.
  List<TpActionMenuSpec> modelRows(
    ComposeCascadeCliGroup group,
    ComposeCascadeProvider p,
    Iterable<String> models,
    String namespace,
  ) {
    /// The row suffix shows the configured window first, then the upstream
    /// description when both exist (workbuddy-style model rows). The credit
    /// multiplier is structured and sits at the row's trailing edge.
    TpActionMenuSpec modelRow(String model) {
      final description = modelTooltip?.call(group.cli, p.id, model);
      final window =
          resolveModelContextWindow(p.config, model: model, entryId: model) ??
          reportedContextWindow?.call(group.cli, p.id, model);
      final contextLabel = window == null
          ? null
          : contextWindowLabel?.call(window);
      final String? suffix;
      if (contextLabel == null || contextLabel.isEmpty) {
        suffix = description;
      } else if (description == null || description.isEmpty) {
        suffix = contextLabel;
      } else {
        suffix = '$contextLabel · $description';
      }
      final credit = modelCreditLabel?.call(group.cli, p.id, model);
      final value = CascadeModelPick(
        cli: group.cli,
        providerId: p.id,
        namespace: namespace,
        modelId: model,
      );
      final label = modelLabel?.call(group.cli, p.id, model) ?? model;
      final efforts = p.effortByModel[model] ?? const <String>[];
      if (showEffortLevels && efforts.isNotEmpty) {
        return TpActionMenuSpec.submenu(
          value: value,
          label: label,
          trailingSubtitle: suffix,
          trailingLabel: credit,
          children: [
            TpActionMenuSpec.item(
              value: value,
              label: defaultEffortLabel,
              selected: false,
            ),
            for (final e in efforts)
              TpActionMenuSpec.item(
                value: CascadeEffortPick(
                  cli: group.cli,
                  providerId: p.id,
                  namespace: namespace,
                  modelId: model,
                  effort: e,
                ),
                label: e,
              ),
          ],
        );
      }
      return TpActionMenuSpec.item(
        value: value,
        label: label,
        trailingSubtitle: suffix,
        trailingLabel: credit,
      );
    }

    return [for (final model in models) modelRow(model)];
  }

  /// The edit submenu lists every model with its current window; picking one
  /// opens the editor. It lives one level below the provider (or the namespace
  /// group) so selecting a model keeps its original one-click behavior.
  List<TpActionMenuSpec> contextWindowEditRows(
    ComposeCascadeCliGroup group,
    ComposeCascadeProvider p,
    Iterable<String> models,
    String namespace,
  ) {
    final editLabel = contextWindowEditLabel;
    if (editLabel == null || models.isEmpty) {
      return const [];
    }
    return [
      const TpActionMenuSpec.divider(),
      TpActionMenuSpec.submenu(
        label: editLabel,
        children: [
          for (final model in models)
            TpActionMenuSpec.item(
              value: CascadeContextWindowEditRequest(
                cli: group.cli,
                providerId: p.id,
                modelId: model,
                namespace: namespace,
              ),
              label: modelLabel?.call(group.cli, p.id, model) ?? model,
              subtitleSuffix: contextWindowValueLabel(p, model),
            ),
        ],
      ),
    ];
  }

  List<TpActionMenuSpec> providerChildren(
    ComposeCascadeCliGroup group,
    ComposeCascadeProvider p,
  ) {
    final grouped = p.groups.isNotEmpty;
    final rows = <TpActionMenuSpec>[
      if (!grouped)
        if (p.catalogLoading && p.models.isEmpty)
          TpActionMenuSpec.item(
            value: const CascadeModelCatalogLoading(),
            label: modelsLoadingLabel,
            enabled: false,
            iconWidget: const ComposeCascadeCatalogSpinner(),
          )
        else if (p.models.isEmpty)
          TpActionMenuSpec.item(
            value: null,
            label: noModelsLabel,
            enabled: false,
          )
        else
          ...modelRows(group, p, p.models, '')
      else
        for (final g in p.groups)
          TpActionMenuSpec.submenu(
            label: g.namespace,
            searchable: true,
            children: [
              ...modelRows(group, p, g.models, g.namespace),
              // Custom ids are offered per layer: a model that is not in the
              // catalog yet still belongs to the namespace the user picked.
              if (p.supportsCustomModelEntry) ...[
                const TpActionMenuSpec.divider(),
                TpActionMenuSpec.item(
                  value: CascadeCustomModelRequest(
                    cli: group.cli,
                    providerId: p.id,
                    namespace: g.namespace,
                  ),
                  label: customModelIdLabel,
                ),
              ],
              ...contextWindowEditRows(group, p, g.models, g.namespace),
            ],
          ),
      if (!grouped && p.supportsCustomModelEntry) ...[
        const TpActionMenuSpec.divider(),
        TpActionMenuSpec.item(
          value: CascadeCustomModelRequest(cli: group.cli, providerId: p.id),
          label: customModelIdLabel,
        ),
      ],
      if (!grouped) ...contextWindowEditRows(group, p, p.models, ''),
    ];
    if (p.refreshable) {
      final loading =
          p.catalogLoading ||
          (catalogLoads?.isLoadingSource(group.cli, p.catalogSourceKey) ??
              false);
      rows.addAll([
        const TpActionMenuSpec.divider(),
        TpActionMenuSpec.item(
          value: CascadeModelRefreshRequest(
            cli: group.cli,
            providerId: p.id,
          ),
          label: loading ? modelsLoadingLabel : refreshModelsLabel,
          closeOnTap: false,
          enabled: !loading,
          trailing: ComposeCascadeRefreshChip(loading: loading),
          onAction: () {
            final future = onRefreshModels?.call(
              group.cli,
              p.id,
              p.config,
            );
            if (future != null) {
              catalogLoads?.trackLoadingSource(
                group.cli,
                p.catalogSourceKey,
                future,
              );
            }
          },
        ),
      ]);
    }
    return rows;
  }

  TpActionMenuSpec providerSpec(
    ComposeCascadeCliGroup group,
    ComposeCascadeProvider p,
  ) {
    return TpActionMenuSpec.submenu(
      value: p.id,
      label: p.name,
      searchable: true,
      onOpen: () {
        // Only refreshable providers have a catalog to reload; tracking the
        // others would flash the loading row for a provider that stays static.
        if (!p.refreshable) return;
        final future = onModelsOpened?.call(group.cli, p.id, p.config);
        if (future != null) {
          catalogLoads?.trackLoadingSource(
            group.cli,
            p.catalogSourceKey,
            future,
          );
        }
      },
      children: providerChildren(group, p),
    );
  }

  final hasProviderRows = cliGroups.any((g) => g.providers.isNotEmpty);

  final specs = <TpActionMenuSpec>[
    if (presets.isEmpty)
      TpActionMenuSpec.item(
        value: null,
        icon: Icons.terminal_outlined,
        label: emptyHintLabel,
        enabled: false,
      )
    else
      TpActionMenuSpec.submenu(
        value: null,
        label: presetsLabel,
        children: [
          TpActionMenuSpec.scroll(
            maxHeight: kComposeCascadePresetsMaxHeight,
            children: [
              for (final preset in presets)
                TpActionMenuSpec.item(
                  value: preset.id,
                  iconWidget: _PresetCliMenuIcon(cli: preset.cli),
                  label: preset.name,
                  selected: preset.id == selectedPresetId,
                ),
            ],
          ),
        ],
      ),
    const TpActionMenuSpec.divider(),
    if (!hasProviderRows)
      TpActionMenuSpec.item(
        value: null,
        icon: Icons.cloud_off_outlined,
        label: emptyProvidersLabel,
        enabled: false,
      )
    else
      for (final group in cliGroups)
        if (!groupByCli)
          for (final p in group.providers) providerSpec(group, p)
        else if (group.providers.isNotEmpty)
          TpActionMenuSpec.submenu(
            value: group.cli,
            iconWidget: _PresetCliMenuIcon(cli: group.cli),
            label: group.cli.value,
            children: [for (final p in group.providers) providerSpec(group, p)],
          ),
    if (hasProviderRows) const TpActionMenuSpec.divider(),
    if (showSavePreset)
      TpActionMenuSpec.item(
        value: ComposeModelPresetChipAction.savePreset,
        icon: Icons.bookmark_add_outlined,
        label: savePresetLabel,
      ),
    if (showManagePresets)
      TpActionMenuSpec.item(
        value: ComposeModelPresetChipAction.manage,
        icon: Icons.add,
        label: managePresetsLabel,
      ),
    if (providerConfigLabel != null)
      TpActionMenuSpec.item(
        value: ComposeModelPresetChipAction.configureProviders,
        icon: Icons.settings_outlined,
        label: providerConfigLabel,
      ),
  ];
  return specs;
}

/// Summary label for Simple launch model chips (preset or custom four-tuple).
///
/// Custom mode omits CLI text — the chip leading [CliBrandIcon] already
/// identifies the tool (same visual pattern as presets that show only a name).
String simpleLaunchChipLabel({
  required String? presetName,
  required AgentId? cli,
  required String? provider,
  required String? model,
  required String emptyLabel,
}) {
  final trimmedPreset = presetName?.trim() ?? '';
  if (trimmedPreset.isNotEmpty) return trimmedPreset;
  if (cli == null) return emptyLabel;

  final trimmedModel = model?.trim() ?? '';
  if (trimmedModel.isNotEmpty) return trimmedModel;

  final trimmedProvider = provider?.trim() ?? '';
  if (trimmedProvider.isNotEmpty) return trimmedProvider;

  return emptyLabel;
}

class _PresetCliMenuIcon extends StatelessWidget {
  const _PresetCliMenuIcon({required this.cli});

  final AgentId cli;

  @override
  Widget build(BuildContext context) {
    return CliBrandIcon(
      cli: cli,
      size: TpActionMenuMetrics.iconSize(context),
      borderRadius: 4,
      showBorder: false,
    );
  }
}

/// Trailing status chip for the "refresh models" row.
class ComposeCascadeRefreshChip extends StatelessWidget {
  const ComposeCascadeRefreshChip({super.key, required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 24,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(9),
      ),
      child: loading
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(Icons.refresh, size: 13, color: cs.onSurfaceVariant),
    );
  }
}
