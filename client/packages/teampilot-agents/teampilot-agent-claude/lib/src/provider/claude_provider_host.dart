import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../widgets/claude_provider_form_section.dart';
import 'claude_live_import.dart';
import 'claude_model_catalog.dart';
import 'claude_official_provider.dart';
import 'claude_provider.dart';
import 'claude_provider_credentials_service.dart';
import 'claude_session_home_materializer.dart';

/// Claude's live catalog: API-key rows use the `/models` cache, linked
/// accounts use the OAuth token; the static package catalog is the fallback.
final class ClaudeCatalogSource implements ModelCatalogSource {
  const ClaudeCatalogSource(this._modelsService);

  final AgentApiModelCatalog? _modelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    // Account (linked OAuth) rows can list their models too; the live cache
    // only exists after refreshModelCatalog read a usable token.
    final canUseLive =
        provider != null &&
        (provider.apiKey.trim().isNotEmpty ||
            isOfficialClaudeProvider(provider));
    final live = canUseLive
        ? _modelsService?.modelIdsFor(
                providerId: provider.id,
                provider: provider,
              ) ??
              const []
        : const <String>[];
    if (live.isNotEmpty) return live;
    // Official rows are account-bound: `/models` plus its cache is the only
    // source, so an empty fetch stays empty instead of showing retired ids.
    if (provider != null && isOfficialClaudeProvider(provider)) {
      return const [];
    }
    return ClaudeModelCatalog.knownModelsForProviderId(
      providerId,
      provider: provider,
    );
  }
}

/// App-supplied strings for the Claude provider form section.
final class ClaudeFormLabels {
  const ClaudeFormLabels({
    required this.advancedOptionsLabel,
    required this.authFieldLabel,
    required this.optionLabel,
    required this.hint,
  });

  final String advancedOptionsLabel;
  final String authFieldLabel;
  final String Function(String) optionLabel;
  final String hint;
}

/// Host side of the Claude provider: live import, live catalogs, credential
/// actions, the provider form fields, and session-home materialization.
final class ClaudeProviderHost extends ClaudeProviderCapability
    implements SessionHomeMaterializer {
  ClaudeProviderHost({
    AgentApiModelCatalog? modelsService,
    ClaudeProviderCredentialsService? credentials,
    this.storage,
    this.catalog,
    this.formLabels,
    this.environment = const AgentHostEnvironment.standard(),
  }) : _modelsService = modelsService,
       _credentials = credentials;

  final AgentApiModelCatalog? _modelsService;
  final ClaudeProviderCredentialsService? _credentials;
  final AgentHostEnvironment environment;

  /// Home control-plane storage injected at registry construction; used to
  /// resolve the user home directory and credential artifacts.
  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  /// App-supplied form copy; null keeps the section hidden (pre-configure).
  final ClaudeFormLabels Function(BuildContext context)? formLabels;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => ClaudeLiveImport.loadSnapshot(context, environment: environment);

  @override
  List<ModelCatalogSource> get catalogSources => [
    ClaudeCatalogSource(_modelsService),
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
  }) async {
    final service = _modelsService;
    if (service == null || provider == null) return Future.value();
    var accessToken = '';
    if (provider.apiKey.trim().isEmpty && isOfficialClaudeProvider(provider)) {
      // Subscription rows only expose models through the OAuth token.
      accessToken =
          await _credentials?.readAccessToken(
            providerId,
            binding: ClaudeSessionHomeMaterializer.resolveCredentialBinding(
              provider,
            ),
          ) ??
          '';
      if (accessToken.isEmpty) return;
    }
    await service.ensureLoaded(
      providerId: providerId,
      provider: provider,
      accessToken: accessToken,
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
    final binding = ClaudeSessionHomeMaterializer.resolveCredentialBinding(
      provider,
    );
    return service.probe(
      provider.id,
      binding: binding,
      homeDirectory: _resolveHomeDirectory(),
    );
  }

  String _resolveHomeDirectory() => storage?.home.trim() ?? '';

  @override
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  }) async {
    final service = _credentials;
    if (service == null) return CredentialActionResult.serviceUnavailable();
    final provider = input.provider;
    final binding = provider == null
        ? CredentialBindingKind.linked
        : ClaudeSessionHomeMaterializer.resolveCredentialBinding(provider);
    final home = input.homeDirectory?.trim().isNotEmpty == true
        ? input.homeDirectory!.trim()
        : _resolveHomeDirectory();
    return switch (kind) {
      ProviderCredentialActionKind.login => service.runAuthLogin(
        providerId,
        binding: binding,
        homeDirectory: home,
      ),
      ProviderCredentialActionKind.importGlobal => service.importFromGlobal(
        providerId,
        homeDirectory: home,
        replace: input.replace,
        binding: binding,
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
        binding: binding,
        homeDirectory: home,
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
    final binding = ClaudeSessionHomeMaterializer.resolveCredentialBinding(
      provider,
    );
    final svc = ClaudeProviderCredentialsService(
      storage: storage,
      fs: fs,
      basePath: basePath,
      resolveHomeDirectory: () => home,
    );
    final path = svc.effectiveCredentialPath(
      provider.id,
      binding: binding,
      homeDirectory: home,
    );
    final content = await fs.readString(path);
    if (content == null || content.trim().isEmpty) return null;
    return CredentialFile(
      relativePath:
          '${provider.id}/${ClaudeProviderCredentialsService.credentialsFileName}',
      content: content,
    );
  }

  @override
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  ) {
    final labels = formLabels;
    if (labels == null) return const SizedBox.shrink();
    final copy = labels(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 16),
        ClaudeProviderFormSection(
          apiKeyField: props.apiKeyField,
          onApiKeyFieldChanged: props.onApiKeyFieldChanged,
          advancedOptionsLabel: copy.advancedOptionsLabel,
          authFieldLabel: copy.authFieldLabel,
          optionLabel: copy.optionLabel,
          hint: copy.hint,
        ),
      ],
    );
  }

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) => ClaudeSessionHomeMaterializer(
    storage: storage,
    catalog: catalog,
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
