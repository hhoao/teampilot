import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../cursor_auth_artifacts.dart';
import 'cursor_agent_models_service.dart';
import 'cursor_catalog_source.dart';
import 'cursor_live_import.dart';
import 'cursor_provider.dart';
import 'cursor_provider_credentials_service.dart';
import 'cursor_session_home_materializer.dart';

/// Host side of the Cursor provider: live import/catalog, credential actions,
/// and session-home materialization.
final class CursorProviderHost extends CursorProviderCapability
    implements SessionHomeMaterializer {
  CursorProviderHost({
    CursorAgentModelsService? modelsService,
    CursorProviderCredentialsService? credentials,
    this.storage,
    this.catalog,
    this.environment = const AgentHostEnvironment.standard(),
  }) : _modelsService = modelsService,
       _credentials = credentials;

  final AgentHostEnvironment environment;

  final CursorAgentModelsService? _modelsService;
  final CursorProviderCredentialsService? _credentials;

  /// Home control-plane storage injected at registry construction.
  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => CursorLiveImport.loadSnapshot(context);

  @override
  List<ModelCatalogSource> get catalogSources => [
    CursorAgentCatalogSource(_modelsService),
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
    return service.ensureLoaded(
      providerId: providerId,
      executable: executable,
      forceRefresh: forceRefresh,
    );
  }

  @override
  String defaultModel({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final fromAgent =
        _modelsService?.defaultModelIdFor(providerId: providerId).trim() ?? '';
    if (fromAgent.isNotEmpty) return fromAgent;
    return resolveDefaultProviderModel(
      this,
      provider: provider,
      providerId: providerId,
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
    final path = input.pickedPath?.trim() ?? '';
    return switch (kind) {
      ProviderCredentialActionKind.login => service.runAuthLogin(providerId),
      ProviderCredentialActionKind.importGlobal => service.importFromGlobal(
        providerId,
        homeDirectory: input.homeDirectory?.trim() ?? '',
        replace: input.replace,
      ),
      ProviderCredentialActionKind.importDirectory =>
        path.isEmpty
            ? CredentialActionResult.failure(
                const CredentialActionFailure(
                  code: CredentialActionFailureCode.pathRequired,
                ),
              )
            : _importCursorPath(
                service,
                providerId: providerId,
                path: path,
                replace: input.replace,
              ),
      ProviderCredentialActionKind.importFile =>
        path.isEmpty
            ? CredentialActionResult.failure(
                const CredentialActionFailure(
                  code: CredentialActionFailureCode.pathRequired,
                ),
              )
            : service.importAuthJsonFile(
                providerId,
                path,
                replace: input.replace,
              ),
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
    final toolRoot = fs.pathContext.join(
      basePath,
      'providers',
      provider.cli.value,
    );
    final probe = await CursorProviderCredentialsService(
      storage: storage,
      fs: fs,
      basePath: basePath,
    ).probe(provider.id);
    if (!probe.isReady) return null;
    final content = await fs.readString(probe.credentialPath);
    if (content == null || content.trim().isEmpty) return null;
    final relative = fs.pathContext.relative(
      probe.credentialPath,
      from: toolRoot,
    );
    return CredentialFile(relativePath: relative, content: content);
  }

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) => CursorSessionHomeMaterializer(
    storage: storage,
    catalog: catalog,
    hostEnvironment: environment,
  ).materializeSessionHome(ctx);
}

Future<CredentialActionResult> _importCursorPath(
  CursorProviderCredentialsService service, {
  required String providerId,
  required String path,
  required bool replace,
}) async {
  if (path.endsWith('auth.json')) {
    return service.importAuthJsonFile(providerId, path, replace: replace);
  }
  return service.importFromCursorDirectory(providerId, path, replace: replace);
}

final _noopCatalogUpdates = _NoopListenable();

final class _NoopListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
