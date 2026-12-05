import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider/codex_auth_artifacts.dart';
import 'codex_catalog_source.dart';
import 'codex_live_import.dart';
import 'codex_models_service.dart';
import 'codex_provider.dart';
import 'codex_provider_credentials_service.dart';
import 'codex_session_home_materializer.dart';

/// Host side of the Codex provider: live import/catalogs, credentials,
/// and session-home materialization.
final class CodexProviderHost extends CodexProviderCapability
    implements SessionHomeMaterializer {
  CodexProviderHost({
    AgentApiModelCatalog? modelsService,
    CodexProviderCredentialsService? credentials,
    this.cliModelsService,
    this.storage,
    this.catalog,
    this.environment = const AgentHostEnvironment.standard(),
  }) : _modelsService = modelsService,
       _credentials = credentials;

  final AgentHostEnvironment environment;

  final AgentApiModelCatalog? _modelsService;
  final CodexProviderCredentialsService? _credentials;

  /// Live `codex debug models` catalog; absent in the pre-configure registry.
  final CodexModelsService? cliModelsService;

  /// Home control-plane storage injected at registry construction.
  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => CodexLiveImport.loadSnapshot(context, environment: environment);

  @override
  List<ModelCatalogSource> get catalogSources => [
    CodexCatalogSource(_modelsService, cliModelsService),
  ];

  @override
  late final Listenable catalogUpdates = _mergedCatalogUpdates();

  Listenable _mergedCatalogUpdates() {
    final http = _modelsService;
    final cli = cliModelsService;
    return Listenable.merge([
      if (http != null) http.catalogUpdates,
      if (cli != null) cli.catalogUpdates,
    ]);
  }

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {
    if (provider == null) return;
    // API-key rows answer from their own `/models` endpoint; account (OAuth)
    // rows get the CLI's bundled catalog, which a plain API call cannot see.
    if (provider.apiKey.trim().isNotEmpty) {
      await _modelsService?.ensureLoaded(
        providerId: providerId,
        provider: provider,
        forceRefresh: forceRefresh,
      );
      return;
    }
    if (provider.baseUrl.trim().isNotEmpty) return;
    await cliModelsService?.ensureLoaded(
      providerId: providerId,
      executable: executable,
      forceRefresh: forceRefresh,
    );
  }

  @override
  Future<CredentialProbe> probe(AppProviderConfig provider) async {
    final service = _credentials;
    if (service == null) {
      return CredentialProbe(
        providerId: provider.id,
        status: CredentialStatus.missing,
        credentialPath: '',
      );
    }
    return service.probe(provider.id);
  }

  @override
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  }) async {
    final service = _credentials;
    if (service == null) return CredentialActionResult.serviceUnavailable();
    return switch (kind) {
      ProviderCredentialActionKind.login => service.runAuthLogin(providerId),
      ProviderCredentialActionKind.importGlobal => service.importFromGlobal(
        providerId,
        homeDirectory: input.homeDirectory?.trim() ?? '',
        replace: input.replace,
      ),
      ProviderCredentialActionKind.importFile => service.importFromFile(
        providerId,
        input.pickedPath?.trim() ?? '',
        replace: input.replace,
      ),
      ProviderCredentialActionKind.importDirectory =>
        CredentialActionResult.unsupported(),
      ProviderCredentialActionKind.revoke => service.revokeCredentials(
        providerId,
      ),
    };
  }

  @override
  Future<CredentialFile?> exportCredential({
    required AgentWritableFileSystem fs,
    required String basePath,
    required String home,
    required AppProviderConfig provider,
  }) async {
    final storage = this.storage;
    if (storage == null) return null;
    final path = CodexProviderCredentialsService(
      storage: storage,
      fs: fs,
      basePath: basePath,
    ).credentialPath(provider.id);
    final content = await fs.readString(path);
    if (content == null || content.trim().isEmpty) return null;
    return CredentialFile(
      relativePath: '${provider.id}/${CodexAuthArtifacts.authFileName}',
      content: content,
    );
  }

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) => CodexSessionHomeMaterializer(
    storage: storage,
    catalog: catalog,
    hostEnvironment: environment,
  ).materializeSessionHome(ctx);
}
