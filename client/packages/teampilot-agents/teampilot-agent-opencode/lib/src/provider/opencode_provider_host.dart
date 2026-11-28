import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../opencode_config.dart';
import '../opencode_go_layer.dart';
import '../widgets/opencode_provider_form_section.dart';
import 'opencode_catalog_source.dart';
import 'opencode_hook_contributions.dart';
import 'opencode_live_import.dart';
import 'opencode_model_namespace.dart';
import 'opencode_models_service.dart';
import 'opencode_provider.dart';
import 'opencode_session_home_materializer.dart';

/// App-supplied strings for the OpenCode form section.
final class OpencodeFormLabels {
  const OpencodeFormLabels({
    required this.title,
    required this.onLabel,
    required this.offLabel,
  });

  final String title;
  final String onLabel;
  final String offLabel;
}

/// Host side of the OpenCode provider: live import/models.dev catalogs, the
/// provider form's extra section and session-home materialization.
final class OpencodeProviderHost extends OpencodeProviderCapability
    implements SessionHomeMaterializer {
  OpencodeProviderHost({
    OpencodeModelsService? modelsService,
    this.storage,
    this.catalog,
    this.formLabels,
    this.environment = const AgentHostEnvironment.standard(),
  }) : _modelsService = modelsService;

  final AgentHostEnvironment environment;

  final OpencodeModelsService? _modelsService;

  /// Home control-plane storage injected at registry construction; decides
  /// whether the host loopback bridge exe is reachable (native backend).
  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  /// App-supplied form copy; null keeps the section hidden (pre-configure).
  final OpencodeFormLabels Function(BuildContext context)? formLabels;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => OpencodeLiveImport.loadSnapshot(context);

  @override
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  ) {
    final labels = formLabels;
    if (labels == null) return const SizedBox.shrink();
    final copy = labels(context);
    return OpencodeProviderFormSection(
      subscription:
          props.extra[OpencodeFormExtraKeys.subscription]?.toString() ?? '',
      onSubscriptionChanged: (value) {
        props.onExtraChanged({
          ...props.extra,
          OpencodeFormExtraKeys.subscription: value,
        });
      },
      title: copy.title,
      onLabel: copy.onLabel,
      offLabel: copy.offLabel,
    );
  }

  @override
  List<ProviderModelGroup> modelGroups({
    required AppProviderConfig provider,
    required String currentModel,
  }) {
    final subscription = opencodeSubscriptionKey(provider);
    if (subscription.isEmpty) return const [];
    final go = catalogModelsFor(_modelsService, subscription);
    final zen = [
      for (final model in catalogModelsFor(
        _modelsService,
        OpencodeModelNamespace.zen,
      ))
        if (!go.contains(model)) model,
    ];
    return [
      if (go.isNotEmpty)
        ProviderModelGroup(namespace: subscription, models: go),
      if (zen.isNotEmpty)
        ProviderModelGroup(namespace: OpencodeModelNamespace.zen, models: zen),
    ];
  }

  @override
  List<ModelCatalogSource> get catalogSources => [
    OpencodeCatalogSource(_modelsService),
  ];

  @override
  Listenable get catalogUpdates =>
      _modelsService?.catalogUpdates ?? _noopCatalogUpdates;

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) {
    final service = _modelsService;
    if (service == null) return Future.value();
    return service.ensureLoaded(forceRefresh: forceRefresh);
  }

  /// Assembles profile-provided hooks before the OpenCode-specific writer.
  static Future<List<HookEntry>> assembleHookEntries({
    required Iterable<HookEntry> entries,
    TeamMemberConfig? member,
    HookContributionProvider? hookLibraryProvider,
    HookContributionProvider? runtimeEventProvider,
    Iterable<HookContributionProvider> resourceHookProviders = const [],
  }) => assembleOpencodeHookEntries(
    entries: entries,
    member: member,
    hookLibraryProvider: hookLibraryProvider,
    runtimeEventProvider: runtimeEventProvider,
    resourceHookProviders: resourceHookProviders,
  );

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) => OpencodeSessionHomeMaterializer(
    storage: storage,
    catalog: catalog,
    modelsService: _modelsService,
    hostEnvironment: environment,
  ).materializeSessionHome(ctx);
}

final _noopCatalogUpdates = _NoopListenable();

final class _NoopListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
