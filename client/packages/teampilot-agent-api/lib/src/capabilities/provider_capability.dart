import 'package:flutter/widgets.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../agent_ports.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../provider/catalog_types.dart';
import '../provider/credential_action_types.dart';
import '../provider/credential_binding_kind.dart';
import '../provider/credential_file.dart';
import '../provider/effort_types.dart';
import '../provider/form_types.dart';
import '../provider/model_helpers.dart';

/// One bucket of [ProviderCapability.modelCandidates] for hierarchical pickers
/// (e.g. OpenCode: `opencode-go` / `opencode`).
///
/// [ProviderCapability] whose model candidates are the union of its
/// [catalogSources] plus the provider record and the current value.
abstract base class CatalogModelCapability implements ProviderCapability {
  const CatalogModelCapability();

  @override
  String? get launchSettingsFileEnvKey => null;

  @override
  String? get credentialSectionTitleKey => null;

  @override
  ProviderCredentialSuccessStyle get credentialSuccessStyle =>
      ProviderCredentialSuccessStyle.updated;

  @override
  ProviderCredentialFailureStyle get credentialFailureStyle =>
      ProviderCredentialFailureStyle.updateFailed;

  @override
  String? get credentialRevokeConfirmMessageKey => null;

  @override
  String? get credentialBindingDirectory => null;

  @override
  String? get effortConfigKey => null;

  @override
  Widget buildCredentialBindingSection(
    BuildContext context,
    ProviderCredentialBindingSectionProps props,
  ) => const SizedBox.shrink();

  @override
  String normalizeCredentialImportPath({
    required ProviderCredentialActionKind kind,
    required String path,
  }) => path;

  /// No config fixups by default; a CLI with a bespoke schema overrides this.
  @override
  Map<String, Object?> normalizeConfig({
    required String providerId,
    required Map<String, Object?> config,
  }) => config;

  /// Flat one-level picker by default; see [ProviderCapability.modelGroups].
  @override
  List<ProviderModelGroup> modelGroups({
    required AppProviderConfig provider,
    required String currentModel,
  }) => const [];

  /// Built-in catalogs merged before the provider record. Order is irrelevant
  /// (results are deduped and sorted).
  List<ModelCatalogSource> get catalogSources;

  @override
  List<String> modelCandidates({
    required AppProviderConfig? provider,
    required String providerId,
    required String currentModel,
  }) {
    final builtIn = <String>[];
    for (final source in catalogSources) {
      builtIn.addAll(
        source.modelsFor(provider: provider, providerId: providerId),
      );
    }
    return mergeProviderModelCandidates(
      builtInCatalog: builtIn,
      provider: provider,
      currentModel: currentModel,
    );
  }

  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => providerId.trim();
}

/// Launch precedence: member → team → provider config → capability default.
String resolveLaunchEffort({
  required ProviderCapability capability,
  required AgentId cli,
  required EffortResolveContext context,
}) {
  final model = resolveContextModel(context);
  if (!capability.isApplicable(model: model)) return '';

  final memberEffort = context.member?.effort.trim() ?? '';
  if (memberEffort.isNotEmpty &&
      capability.memberPickerPlacement(provider: context.provider) !=
          EffortPickerPlacement.hidden) {
    return memberEffort;
  }

  final teamEffort = context.team?.effortForCli(cli).trim() ?? '';
  if (teamEffort.isNotEmpty &&
      capability.teamPickerPlacement() != EffortPickerPlacement.hidden) {
    return teamEffort;
  }

  final provider = context.provider;
  final providerEffort = _providerConfiguredEffort(provider);
  if (provider != null &&
      providerEffort.isNotEmpty &&
      capability.providerPickerPlacement(provider) !=
          EffortPickerPlacement.hidden) {
    return providerEffort;
  }

  return capability.defaultEffort(model: model, provider: context.provider);
}

String _providerConfiguredEffort(AppProviderConfig? provider) {
  if (provider == null) return '';
  final fromConfig = provider.config['model_reasoning_effort']
      ?.toString()
      .trim();
  if (fromConfig != null && fromConfig.isNotEmpty) return fromConfig;
  final reasoningEffort = provider.config['reasoningEffort']?.toString().trim();
  if (reasoningEffort != null && reasoningEffort.isNotEmpty) {
    return reasoningEffort;
  }
  final effort = provider.config['effort']?.toString().trim();
  if (effort != null && effort.isNotEmpty) return effort;
  return '';
}

// provider helper

/// ProviderHub 契约:该 CLI 的 provider 目录、表单、模型、凭证、effort。
///
/// 一个 CLI 一个实现;consumer 用 `registry.capability<ProviderCapability>(cli)`
/// 查询,不再散落 `if (cli == …)` 分支。
class ProviderCredentialBindingSectionProps {
  const ProviderCredentialBindingSectionProps({
    required this.value,
    required this.title,
    required this.linkedLabel,
    required this.isolatedLabel,
    required this.linkedHint,
    required this.isolatedHint,
    required this.onChanged,
  });

  final CredentialBindingKind value;
  final String title;
  final String linkedLabel;
  final String isolatedLabel;
  final String linkedHint;
  final String isolatedHint;
  final ValueChanged<CredentialBindingKind> onChanged;
}

abstract interface class ProviderCapability implements AgentCapability {
  // ---- ProviderCatalogCapability ----
  AgentId get catalogCli;

  /// Preferred official catalog id used when a Simple launch provider is unset.
  /// Null when the CLI has no official catalog row (flashskyai).
  String? get defaultOfficialProviderId;

  /// Env key for a per-session settings file injected at launch.
  /// Null when the CLI does not use a settings-file env var.
  String? get launchSettingsFileEnvKey => null;

  /// Scans the user's global CLI install for importable provider rows.
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  );

  // ---- ProviderDisplayCapability ----
  bool get hasModelPanel;
  bool get showModelCount;
  bool get supportsDelegate;
  bool get supportsOAuthCredentials;
  bool get usesLlmConfigJsonPreview;

  // ---- ProviderFormCapability ----
  List<AppProviderPreset> get presets;
  String? get effortConfigKey => null;
  Map<String, Object?> defaultConfig();
  String defaultApiKeyField();
  String normalizeApiKeyField(String? raw);
  Map<String, Object?> configForCliSwitch();

  /// 持久化前的 per-CLI 配置修补（如把 provider id 写进模型条目）。
  /// 默认原样返回，见 [CatalogModelCapability.normalizeConfig]。
  Map<String, Object?> normalizeConfig({
    required String providerId,
    required Map<String, Object?> config,
  });
  Map<String, Object?> extraFromExisting(AppProviderConfig? existing);
  Map<String, Object?> extraFromPreset(AppProviderPreset preset);
  Map<String, Object?> buildConfig(ProviderFormInput input);
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  );

  // ---- ProviderModelCapability(+Refreshable) ----
  ProviderModelPickerMode pickerMode(AppProviderConfig provider);
  List<String> modelCandidates({
    required AppProviderConfig? provider,
    required String providerId,
    required String currentModel,
  });
  bool get supportsModelTiers;

  /// Optional labeled buckets of [modelCandidates] for multi-level pickers.
  ///
  /// Empty (the default) keeps the flat one-level list every other CLI uses.
  /// CLIs whose one catalog row spans several upstream namespaces (e.g. a paid
  /// subscription plus a free tier) return one group per namespace so the pick
  /// itself carries the namespace — nothing has to be re-derived at launch.
  List<ProviderModelGroup> modelGroups({
    required AppProviderConfig provider,
    required String currentModel,
  }) => const [];

  /// Live catalog change notifications; no-op for non-refreshable CLIs.
  Listenable get catalogUpdates => _emptyCatalogUpdates;

  /// Refreshes the live model catalog; no-op for non-refreshable CLIs.
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {}

  /// Identity of the model catalog this provider reads. Providers that return
  /// the same key share one cache entry, one in-flight fetch, and one refresh.
  ///
  /// Concrete capabilities that extend [CatalogModelCapability] inherit the
  /// effective default from that class; this body only serves direct implementers.
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => providerId.trim();

  // ---- ProviderCredentialCapability + CredentialBindingCapability ----
  /// Whether [provider] participates in credential concepts (OAuth actions or
  /// link/isolated binding) for this CLI.
  bool appliesTo(AppProviderConfig provider);
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider);

  /// Optional localization key for the credential section title. When absent,
  /// the host renders the CLI's normal localized display name.
  String? get credentialSectionTitleKey;

  /// Generic result-copy variants; the host owns the localized sentences.
  ProviderCredentialSuccessStyle get credentialSuccessStyle =>
      ProviderCredentialSuccessStyle.updated;
  ProviderCredentialFailureStyle get credentialFailureStyle =>
      ProviderCredentialFailureStyle.updateFailed;
  String? get credentialRevokeConfirmMessageKey;

  Future<CredentialProbe> probe(AppProviderConfig provider);
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  });
  bool hidesApiKeyFields(AppProviderConfig provider);

  /// Normalizes a picked credential path before executing an import action.
  String normalizeCredentialImportPath({
    required ProviderCredentialActionKind kind,
    required String path,
  });

  /// Whether this CLI supports the link-vs-isolated credential binding
  /// concept (only claude). Other CLIs return false so the binding UI and
  /// binding writes stay claude-only, matching the pre-merge capability
  /// absence.
  bool get supportsCredentialBinding => false;
  String? get credentialBindingDirectory => null;
  CredentialBindingKind defaultBinding(AppProviderConfig provider);
  Map<String, Object?> withBinding(
    Map<String, Object?> config,
    CredentialBindingKind binding,
  );

  Widget buildCredentialBindingSection(
    BuildContext context,
    ProviderCredentialBindingSectionProps props,
  ) => const SizedBox.shrink();

  // ---- CredentialExportCapability ----
  Future<CredentialFile?> exportCredential({
    required AgentWritableFileSystem fs,
    required String basePath,
    required String home,
    required AppProviderConfig provider,
  });

  // ---- CliEffortCapability ----
  EffortPickerPlacement teamPickerPlacement();
  EffortPickerPlacement memberPickerPlacement({AppProviderConfig? provider});
  EffortPickerPlacement providerPickerPlacement(AppProviderConfig provider);
  bool isApplicable({required String model});
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  });
  String defaultEffort({required String model, AppProviderConfig? provider});
}

/// Marker: this CLI's model catalog can be refreshed live
/// (`cursor-agent models`, models.dev). Consumers use `is` checks to gate
/// refresh affordances; non-refreshable CLIs return no-op members.
abstract interface class RefreshableProviderModelCapability
    implements ProviderCapability {}

/// A live catalog that can say a fetch is still in flight.
///
/// Pickers use this to show a spinner while the CLI model command runs and
/// the candidate list is still empty.
abstract interface class ModelCatalogLoadingCapability {
  bool isModelCatalogLoading(String providerId);
}

/// Optional friendly label for a model id. The id stays the persisted value;
/// only the picker text changes (`qfmodel` → `Qwen3.8-Flash`).
abstract interface class ModelDisplayNameCapability {
  String? modelDisplayName({
    required String providerId,
    required String modelId,
  });
}

/// Optional capability summary shown when hovering a model row.
abstract interface class ModelDescriptionCapability {
  String? modelDescription({
    required String providerId,
    required String modelId,
  });
}

/// Optional account credit multiplier shown at the right edge of a model row.
///
/// Structured source for the multiplier: agents whose account catalog exposes
/// it (`_meta.credits`) return it here instead of burying it in the
/// description text.
abstract interface class ModelCreditCapability {
  String? modelCreditMultiplier({
    required String providerId,
    required String modelId,
  });
}

/// Whether the CLI consumes a per-model context-window override, and the
/// window the agent itself reports.
///
/// The compose surface only offers the edit row when the package declares
/// [supportsContextWindowOverride] — the value is written into the provider's
/// model config, and an agent that never reads that key would silently ignore
/// it. [reportedContextWindow] is display-only: it is the window the agent
/// advertised at session time, so a read-only suffix can show the real value
/// without pretending it is user-editable.
abstract interface class ModelContextWindowCapability {
  /// True when `config['models'][*]['contextWindow']` affects this CLI.
  bool get supportsContextWindowOverride;

  /// Window (tokens) the agent reported for [modelId], or null.
  int? reportedContextWindow({
    required String providerId,
    required String modelId,
  });
}

/// Whether [capability] consumes a context-window override.
bool providerSupportsContextWindowOverride(ProviderCapability? capability) {
  if (capability is! ModelContextWindowCapability) return false;
  return (capability as ModelContextWindowCapability)
      .supportsContextWindowOverride;
}

/// Window the agent reported for [modelId], or null when it declares none.
int? providerReportedContextWindow(
  ProviderCapability? capability, {
  required String providerId,
  required String modelId,
}) {
  if (capability is! ModelContextWindowCapability) return null;
  return (capability as ModelContextWindowCapability).reportedContextWindow(
    providerId: providerId,
    modelId: modelId,
  );
}

/// Picker label for [modelId], falling back to the raw id.
String providerModelLabel(
  ProviderCapability? capability, {
  required String providerId,
  required String modelId,
}) {
  final display = capability is ModelDisplayNameCapability
      ? (capability as ModelDisplayNameCapability).modelDisplayName(
          providerId: providerId,
          modelId: modelId,
        )
      : null;
  final trimmed = display?.trim() ?? '';
  return trimmed.isEmpty ? modelId : trimmed;
}

/// Hover text for [modelId], or null when the CLI has no description.
String? providerModelDescription(
  ProviderCapability? capability, {
  required String providerId,
  required String modelId,
}) {
  final text = capability is ModelDescriptionCapability
      ? (capability as ModelDescriptionCapability).modelDescription(
          providerId: providerId,
          modelId: modelId,
        )
      : null;
  final trimmed = text?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

/// Credit multiplier text for [modelId], or null when the CLI reports none.
String? providerModelCreditMultiplier(
  ProviderCapability? capability, {
  required String providerId,
  required String modelId,
}) {
  if (capability is! ModelCreditCapability) return null;
  final text = (capability as ModelCreditCapability).modelCreditMultiplier(
    providerId: providerId,
    modelId: modelId,
  );
  final trimmed = text?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// Context window (tokens) configured on the model row in [provider]'s
/// `config['models']`, or null when the model keeps the CLI default.
///
/// Rows are keyed by their stable entry id, which may differ from the served
/// model id, so the lookup tries the entry id first, then the key as a model
/// id, then the row's own `model` field. [legacyProviderFallback] keeps
/// Qoder's old provider-wide `config['contextWindow']` working for providers
/// saved before windows moved to individual models.
int? resolveModelContextWindow(
  AppProviderConfig? provider, {
  String? model,
  String? entryId,
  bool legacyProviderFallback = false,
}) {
  final wantedModel = model?.trim() ?? '';
  final wantedEntry = entryId?.trim() ?? '';
  final rawModels = provider?.config['models'];
  if (rawModels is Map) {
    Map? byEntry;
    Map? byKeyAsModel;
    Map? byModelField;
    for (final entry in rawModels.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      final key = entry.key.toString().trim();
      final rowModel = (value['model'] as String? ?? '').trim();
      if (wantedEntry.isNotEmpty && key == wantedEntry) {
        byEntry ??= value;
      }
      if (wantedModel.isNotEmpty && key == wantedModel) {
        byKeyAsModel ??= value;
      }
      if (wantedModel.isNotEmpty && rowModel == wantedModel) {
        byModelField ??= value;
      }
    }
    for (final row in [byEntry, byKeyAsModel, byModelField]) {
      final window = _positiveInt(row?['contextWindow']);
      if (window != null) return window;
    }
  }
  if (!legacyProviderFallback) return null;
  return _positiveInt(provider?.config['contextWindow']);
}

int? _positiveInt(Object? raw) {
  final value = switch (raw) {
    int() => raw,
    num() => raw.toInt(),
    String() => int.tryParse(raw.trim()),
    _ => null,
  };
  return value != null && value > 0 ? value : null;
}
