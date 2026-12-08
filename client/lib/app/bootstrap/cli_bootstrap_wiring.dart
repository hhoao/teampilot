import '../../services/provider/agent_credential_host_adapter.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import '../../cubits/app_provider_cubit.dart';
import '../../cubits/session_preferences_cubit.dart';
import '../../repositories/app_provider_repository.dart'
    show LinkedCredentialLookup;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import '../../services/host/app_host_environment.dart';
import '../../services/acp/acp_registry_release_source.dart';
import '../../services/cli/binary_archive_installer.dart';
import '../../services/host/host_one_shot_runner_for_context.dart';
import '../../services/host/host_process_starter_for_context.dart';
import '../../services/provider/api_model_catalog_service.dart';
import '../../services/provider/agent_oauth_authority_adapter.dart';
import '../../services/provider/oauth_credential_authority.dart';
import '../../services/provider/session_provider_registry.dart';
import '../../services/provider/provider_credential_host_runner.dart';
import '../../services/remote_download/remote_downloader.dart';
import '../../services/resource_manager/terminal_resource_service.dart';
import '../../services/storage/home_storage.dart';

/// Registers every CLI's bootstrap entry (credentials services, ACP auth
/// sources, model catalogs, installers) on [cliToolRegistry] against the live
/// [homeStorage] plane, and keeps the cached ACP credential sources current by
/// refreshing them whenever [appProviderCubit] publishes.
({CliBootstrap bootstrap, AgentHostEnvironment hostEnvironment})
wireCliBootstrap({
  required HomeStorage homeStorage,
  required AppProviderCubit appProviderCubit,
  required SessionPreferencesCubit sessionPreferencesCubit,
  required RemoteDownloader remoteDownloader,
  required Future<void> Function(Uri uri) openCredentialLoginUrl,
  required LinkedCredentialLookup? linkedCredentialLookup,
}) {
  void onCredentialLoginHint(CredentialLoginProgress progress) {
    appProviderCubit.reportCredentialLoginProgress(progress);
  }

  final acpAdapterReleases = AcpRegistryReleaseSource(storage: homeStorage);

  final credentialHostRunner = ProviderCredentialHostRunner(
    oneShot: () => hostOneShotRunnerForContext(homeStorage.context),
    streaming: () => hostProcessStarterForContext(homeStorage.context),
    openUrl: openCredentialLoginUrl,
    onLoginHint: onCredentialLoginHint,
  );

  final claudeCredentialsService = ClaudeProviderCredentialsService(
    storage: homeStorage,
    fs: homeStorage.fs,
    basePath: homeStorage.paths.basePath,
    resolveClaudeExecutable: () =>
        sessionPreferencesCubit.resolveExecutable(const AgentId('claude')),
    resolveHomeDirectory: () => homeStorage.home,
    hostRunner: AgentCredentialHostAdapter(
      storage: homeStorage,
      runner: credentialHostRunner,
    ),
  );
  final cursorCredentialsService = CursorProviderCredentialsService(
    storage: homeStorage,
    fs: homeStorage.fs,
    basePath: homeStorage.paths.basePath,
    resolveCursorExecutable: () =>
        sessionPreferencesCubit.resolveExecutable(const AgentId('cursor')),
    hostRunner: AgentCredentialHostAdapter(
      storage: homeStorage,
      runner: credentialHostRunner,
    ),
  );
  final codexCredentialsService = CodexProviderCredentialsService(
    storage: homeStorage,
    fs: homeStorage.fs,
    basePath: homeStorage.paths.basePath,
    resolveCodexExecutable: () =>
        sessionPreferencesCubit.resolveExecutable(const AgentId('codex')),
    hostRunner: AgentCredentialHostAdapter(
      storage: homeStorage,
      runner: credentialHostRunner,
    ),
  );
  final opencodeModelsService = OpencodeModelsService(storage: homeStorage);

  // Cached Gemini API key for the ACP agent env (refreshed from provider
  // rows; the ACP credential source is a sync closure).
  String? cachedGeminiApiKey;
  // Cached xAI API key for the ACP/headless env; provider-bound keys are
  // injected per seat, so this is only the app-wide fallback.
  String? cachedGrokApiKey;
  // Cached Claude provider row matching the CLI's selected official-vs-key
  // id for the sync ACP auth source; refreshed alongside the Gemini key.
  AppProviderConfig? cachedClaudeProvider;
  // Cached Codex provider row matching the CLI's selected official-vs-key
  // id for the sync ACP auth source; refreshed alongside Claude / Gemini.
  AppProviderConfig? cachedCodexProvider;

  // Control-plane single owner of the xAI OAuth credential. Constructed here
  // (not in the gateway) because the shell wires it before the bus gateway is
  // created; sessions reach it through the lease endpoint instead.
  final grokAuthority = OAuthCredentialAuthority(
    fs: homeStorage.fs,
    basePath: homeStorage.paths.basePath,
    cliNamespace: 'grok',
    refresher: XaiCredentialRefresher(),
  );
  // Shared control-plane record of "which provider each live seat uses".
  // The adapter writes an entry at materialize time and the endpoint reads it
  // on every lease request, so provider identity is checked against the real
  // session rather than a hardcoded id. No gateway dependency here: the gateway
  // is created later in app_shell, after wireCliBootstrap returns.
  final sessionProviderRegistry = SessionProviderRegistry();
  final grokLeaseEndpoint = CredentialLeaseEndpoint(
    authority: AgentOAuthAuthorityAdapter(grokAuthority),
    sessionProviderId: sessionProviderRegistry.providerFor,
  );
  final grokAdapter = GrokCredentialAdapter(
    authority: AgentOAuthAuthorityAdapter(grokAuthority),
    sessionProviderId: sessionProviderRegistry.providerFor,
    onSessionMaterialized: sessionProviderRegistry.register,
  );
  // One-time migration of the pre-Authority provider store.
  unawaited(grokAuthority.importLegacyAuthJson('xai'));
  // Provider UI reflects fine-grained Authority health (rejected/missing).
  grokAuthority.healthChanges.addListener(() {
    unawaited(appProviderCubit.reconcileCredentials());
  });

  final bootstrap = CliBootstrap({
    'claude': ClaudeBootstrapEntry(
      credentialsService: claudeCredentialsService,
      acpAuthSource: () => claudeAcpAuthForProvider(
        cachedClaudeProvider,
        claudeCredentialsService,
      ),
      modelsService: ApiModelCatalogService(
        storage: homeStorage,
        protocol: ApiModelCatalogProtocol.anthropic,
        cacheDirectory: 'claude_models',
      ),
    ),
    'cursor': CursorBootstrapEntry(
      credentialsService: cursorCredentialsService,
      agentModelsService: CursorAgentModelsService(storage: homeStorage),
    ),
    'codex': CodexBootstrapEntry(
      credentialsService: codexCredentialsService,
      acpAuthSource: () => codexAcpAuthForProvider(cachedCodexProvider),
      codexPathSource: () =>
          sessionPreferencesCubit.resolveExecutable(const AgentId('codex')),
      modelsService: ApiModelCatalogService(
        storage: homeStorage,
        protocol: ApiModelCatalogProtocol.openAi,
        cacheDirectory: 'codex_models',
      ),
    ),
    'opencode': OpencodeBootstrapEntry(modelsService: opencodeModelsService),
    'gemini': GeminiBootstrapEntry(credentialSource: () => cachedGeminiApiKey),
    'grok': GrokBootstrapEntry(
      credentialSource: () => cachedGrokApiKey,
      authority: AgentOAuthAuthorityAdapter(grokAuthority),
      adapter: grokAdapter,
      leaseEndpoint: grokLeaseEndpoint,
      modelsService: GrokModelsService(
        storage: homeStorage,
        authority: AgentOAuthAuthorityAdapter(grokAuthority),
      ),
    ),
    'antigravity': AntigravityBootstrapEntry(
      storage: homeStorage,
      acpInstaller: AntigravityAcpAdapterInstaller(
        storage: homeStorage,
        releases: acpAdapterReleases,
        binary: BinaryArchiveInstaller(
          fs: homeStorage.fs,
          fetch: (uri, {expectedSha256, onProgress, isCancelled}) =>
              remoteDownloader.fetch(
                uri,
                destFileName: 'antigravity-acp.zip',
                expectedSha256: expectedSha256,
                onProgress: onProgress,
                isCancelled: isCancelled,
              ),
        ),
      ),
    ),
  }, storage: homeStorage, acpAdapterReleases: acpAdapterReleases);
  // Keep the cached Gemini API key current: the credential source must be
  // sync (AcpCredentialSource), but provider rows load asynchronously.
  var geminiCredentialRefreshInFlight = false;
  void refreshGeminiCredential() {
    if (geminiCredentialRefreshInFlight) return;
    geminiCredentialRefreshInFlight = true;
    appProviderCubit
        .loadProvidersFor(const AgentId('gemini'))
        .then((providers) {
          final key = providers
              .where((p) => p.id == 'google')
              .map((p) => p.apiKey.trim())
              .firstWhere((k) => k.isNotEmpty, orElse: () => '')
              .trim();
          cachedGeminiApiKey = key.isEmpty ? null : key;
        })
        .catchError((Object _) {})
        .whenComplete(() => geminiCredentialRefreshInFlight = false);
  }

  var grokCredentialRefreshInFlight = false;
  void refreshGrokCredential() {
    if (grokCredentialRefreshInFlight) return;
    grokCredentialRefreshInFlight = true;
    appProviderCubit
        .loadProvidersFor(const AgentId('grok'))
        .then((providers) {
          final key = providers
              .map((p) => p.apiKey.trim())
              .firstWhere((k) => k.isNotEmpty, orElse: () => '')
              .trim();
          cachedGrokApiKey = key.isEmpty ? null : key;
        })
        .catchError((Object _) {})
        .whenComplete(() => grokCredentialRefreshInFlight = false);
  }

  var claudeProviderRefreshInFlight = false;
  void refreshClaudeProvider() {
    if (claudeProviderRefreshInFlight) return;
    claudeProviderRefreshInFlight = true;
    appProviderCubit
        .loadProvidersFor(const AgentId('claude'))
        .then((providers) {
          cachedClaudeProvider = pickClaudeAcpProvider(
            providers: providers,
            selectedId: appProviderCubit
                .state
                .selectedProviderIdByCli[const AgentId('claude')],
          );
        })
        .catchError((Object _) {})
        .whenComplete(() => claudeProviderRefreshInFlight = false);
  }

  var codexProviderRefreshInFlight = false;
  void refreshCodexProvider() {
    if (codexProviderRefreshInFlight) return;
    codexProviderRefreshInFlight = true;
    appProviderCubit
        .loadProvidersFor(const AgentId('codex'))
        .then((providers) {
          cachedCodexProvider = pickCodexAcpProvider(
            providers: providers,
            selectedId: appProviderCubit
                .state
                .selectedProviderIdByCli[const AgentId('codex')],
          );
        })
        .catchError((Object _) {})
        .whenComplete(() => codexProviderRefreshInFlight = false);
  }

  refreshClaudeProvider();
  refreshCodexProvider();
  refreshGeminiCredential();
  refreshGrokCredential();
  // Self-managing: when appProviderCubit closes (shell teardown), the
  // broadcast stream's onDone fires and nothing further is refreshed.
  appProviderCubit.stream.listen((_) {
    refreshClaudeProvider();
    refreshCodexProvider();
    refreshGeminiCredential();
    refreshGrokCredential();
  }, onDone: () {});

  final hostEnvironment = buildAppHostEnvironment(
    registry: AgentCatalog.instance,
    storage: homeStorage,
    linkedCredentialLookup: linkedCredentialLookup,
    sessionCapability: (id) =>
        AgentCatalog.instance.capability<CliSessionCapability>(id) ??
        const DefaultCliConfigLayout(),
    terminalResources: TerminalResourceService.instance,
  );
  AgentCatalog.instance.configure(
    storage: homeStorage,
    bootstrap: bootstrap,
    hostEnvironment: hostEnvironment,
  );
  return (bootstrap: bootstrap, hostEnvironment: hostEnvironment);
}

/// xAI OAuth refresh against the IdP discovered at [_xaiIssuer].
///
/// The token endpoint is resolved through OIDC discovery rather than a
/// hard-coded path, so an IdP-side move does not break refresh.
///
/// Failure split matters: only a `400` / `401` whose OAuth `error` is
/// `invalid_grant` / `invalid_token` means the refresh token itself was
/// rejected (rotated away, revoked) and the Authority may delete it. Other
/// 400/401 codes (`invalid_client`, `unsupported_grant_type`, …) are our own
/// config errors, and network errors, timeouts, `429`, `5xx`, and unparsable
/// bodies are outages — all raise [CredentialTransientException] so the stored
/// refresh token survives.
final class XaiCredentialRefresher implements CredentialRefresher {
  XaiCredentialRefresher({HttpClient? client})
    : _client =
          client ??
          (HttpClient()..connectionTimeout = const Duration(seconds: 10));

  static const _xaiIssuer = 'https://auth.x.ai';
  static const _clientId = 'b1a00492-073a-47ea-816f-4c329264a828';

  final HttpClient _client;
  String? _tokenEndpoint;

  /// Disposes the shared [HttpClient]. The owner can call this on teardown;
  /// refresh reuses a single client for the lifetime of this refresher.
  void close() => _client.close();

  Future<String> _discoverTokenEndpoint() async {
    final cached = _tokenEndpoint;
    if (cached != null) return cached;
    final HttpClientResponse response;
    try {
      final request = await _client.getUrl(
        Uri.parse('$_xaiIssuer/.well-known/openid-configuration'),
      );
      response = await request.close();
    } on Object catch (error) {
      throw CredentialTransientException(error);
    }
    if (response.statusCode != 200) {
      throw CredentialTransientException('discovery ${response.statusCode}');
    }
    final String value;
    try {
      final raw = await response.transform(utf8.decoder).join();
      value =
          (jsonDecode(raw) as Map<String, Object?>)['token_endpoint']
              ?.toString() ??
          '';
    } on Object catch (error) {
      throw CredentialTransientException(error);
    }
    if (value.isEmpty) {
      throw const CredentialTransientException(
        'discovery has no token_endpoint',
      );
    }
    _tokenEndpoint = value;
    return value;
  }

  @override
  Future<CredentialRefreshOutcome> refresh(String refreshToken) =>
      _refresh(refreshToken).timeout(
        const Duration(seconds: 15),
        onTimeout: () =>
            throw const CredentialTransientException('refresh timeout'),
      );

  Future<CredentialRefreshOutcome> _refresh(String refreshToken) async {
    final endpoint = await _discoverTokenEndpoint();
    final HttpClientResponse response;
    final String raw;
    try {
      final request = await _client.postUrl(Uri.parse(endpoint));
      // OAuth 2.0 token requests are form-encoded (RFC 6749 §4.1.3). The IdP
      // rejects a JSON body with 415, which would read as a transient outage
      // and block every launch once the access token expires.
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      );
      request.write(
        Uri(
          queryParameters: {
            'grant_type': 'refresh_token',
            'refresh_token': refreshToken,
            'client_id': _clientId,
          },
        ).query,
      );
      response = await request.close();
      raw = await response.transform(utf8.decoder).join();
    } on Object catch (error) {
      throw CredentialTransientException(error);
    }
    if (response.statusCode == 400 || response.statusCode == 401) {
      // Only an OAuth error naming the refresh token itself may delete the
      // shared RT. `invalid_client` / `unsupported_grant_type` are our own
      // config errors (e.g. a rotated, hard-coded client_id); wiping the RT
      // would sign every seat out for nothing. Treat those as transient so
      // the stored credential survives until we fix the config.
      final error = _oauthError(raw);
      if (error == 'invalid_grant' || error == 'invalid_token') {
        return const RefreshRejected();
      }
      throw CredentialTransientException(
        'token ${response.statusCode}: $error',
      );
    }
    if (response.statusCode != 200) {
      throw CredentialTransientException('token ${response.statusCode}');
    }
    final Map<String, Object?> json;
    try {
      json = jsonDecode(raw) as Map<String, Object?>;
    } on Object catch (error) {
      throw CredentialTransientException(error);
    }
    final access = json['access_token']?.toString() ?? '';
    if (access.isEmpty) {
      throw const CredentialTransientException('empty access_token');
    }
    final next = json['refresh_token']?.toString() ?? refreshToken;
    final seconds = (json['expires_in'] as num?)?.toInt() ?? 3600;
    return RefreshSucceeded(
      accessToken: access,
      refreshToken: next,
      expiresAt: DateTime.now().toUtc().add(Duration(seconds: seconds)),
    );
  }

  /// Reads the OAuth `error` code from a 400/401 body. Returns null for an
  /// empty or unparsable body, which is therefore treated as transient.
  static String? _oauthError(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return decoded['error']?.toString();
    } on Object {
      // Not a JSON OAuth error body.
    }
    return null;
  }
}
