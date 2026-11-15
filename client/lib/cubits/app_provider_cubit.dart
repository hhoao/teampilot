import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/app_provider_config.dart';
import '../models/credential_action_result.dart';
import '../models/llm_config.dart';
import '../repositories/app_provider_repository.dart';
import '../services/storage/home_storage.dart';
import '../repositories/managed_provider_repository.dart';
import '../services/provider/credential_binding.dart';
import '../services/cli/registry/capabilities/provider_capability.dart';
import '../services/cli/registry/agent_ports/app_agent_registry.dart';
import '../services/cli/registry/cli_tool_registry.dart';
import '../services/provider/credential_login_progress.dart';
import '../services/provider/provider_import_service.dart';
import '../services/provider/tool_config_generator.dart';
import '../services/provider_usage/managed_provider_link_binding.dart';
import '../services/vault/credential_capture.dart';
import '../services/vault/vault_ref.dart';
import '../utils/logging/logger.dart';

class AppProviderState extends Equatable {
  const AppProviderState({
    this.selectedCli = kDefaultAgentId,
    this.providersByCli = const {},
    this.selectedProviderIdByCli = const {},
    this.isLoading = false,
    this.statusMessage = '',
    this.credentialLoginProviderId,
    this.credentialLoginDeviceCode,
    this.credentialLoginVerificationUri,
  });

  final AgentId selectedCli;
  final Map<AgentId, List<AppProviderConfig>> providersByCli;
  final Map<AgentId, String?> selectedProviderIdByCli;
  final bool isLoading;
  final String statusMessage;
  final String? credentialLoginProviderId;
  final String? credentialLoginDeviceCode;
  final String? credentialLoginVerificationUri;

  List<AppProviderConfig> get providers =>
      providersByCli[selectedCli] ?? const [];

  List<AppProviderConfig> providersFor(AgentId cli) =>
      providersByCli[cli] ?? const [];

  String? get selectedId => selectedProviderIdByCli[selectedCli];

  AppProviderConfig? get selectedProvider {
    final id = selectedId;
    if (id == null) return null;
    for (final p in providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  AppProviderState copyWith({
    AgentId? selectedCli,
    Map<AgentId, List<AppProviderConfig>>? providersByCli,
    Map<AgentId, String?>? selectedProviderIdByCli,
    bool? isLoading,
    String? statusMessage,
    String? credentialLoginProviderId,
    String? credentialLoginDeviceCode,
    String? credentialLoginVerificationUri,
    bool clearCredentialLogin = false,
  }) {
    return AppProviderState(
      selectedCli: selectedCli ?? this.selectedCli,
      providersByCli: providersByCli ?? this.providersByCli,
      selectedProviderIdByCli:
          selectedProviderIdByCli ?? this.selectedProviderIdByCli,
      isLoading: isLoading ?? this.isLoading,
      statusMessage: statusMessage ?? this.statusMessage,
      credentialLoginProviderId: clearCredentialLogin
          ? null
          : (credentialLoginProviderId ?? this.credentialLoginProviderId),
      credentialLoginDeviceCode: clearCredentialLogin
          ? null
          : (credentialLoginDeviceCode ?? this.credentialLoginDeviceCode),
      credentialLoginVerificationUri: clearCredentialLogin
          ? null
          : (credentialLoginVerificationUri ??
                this.credentialLoginVerificationUri),
    );
  }

  @override
  List<Object?> get props => [
    selectedCli,
    providersByCli,
    selectedProviderIdByCli,
    isLoading,
    statusMessage,
    credentialLoginProviderId,
    credentialLoginDeviceCode,
    credentialLoginVerificationUri,
  ];
}

class AppProviderCubit extends Cubit<AppProviderState> {
  AppProviderCubit({
    required HomeStorage storage,
    AppProviderRepository? repository,
    ProviderImportService? importService,
    String? Function()? flashskyaiExecutablePath,
    ToolConfigGenerator? generator,
    String? basePath,
    Future<void> Function(Uri uri)? openCredentialLoginUrl,
    ManagedProviderRepository? managedProviderRepository,
    VaultCredentialCapture? vaultCapture,
    Future<bool> Function()? ensureVaultUnlocked,
  }) : _repository =
           repository ??
           AppProviderRepository(basePath: basePath, storage: storage),
       _generator = generator ?? const ToolConfigGenerator(),
       _flashskyaiExecutablePath = flashskyaiExecutablePath,
       _importService = importService,
       _openCredentialLoginUrl = openCredentialLoginUrl,
       _storage = storage,
       _managedProviderRepository = managedProviderRepository,
       _vaultCapture = vaultCapture,
       _ensureVaultUnlocked = ensureVaultUnlocked,
       super(const AppProviderState());

  final AppProviderRepository _repository;
  final ToolConfigGenerator _generator;
  final ProviderImportService? _importService;
  final String? Function()? _flashskyaiExecutablePath;
  final Future<void> Function(Uri uri)? _openCredentialLoginUrl;
  final HomeStorage _storage;
  final ManagedProviderRepository? _managedProviderRepository;
  final VaultCredentialCapture? _vaultCapture;
  final Future<bool> Function()? _ensureVaultUnlocked;

  ProviderImportService _importServiceForRequest() {
    return _importService ??
        ProviderImportService(
          storage: _storage,
          repository: _repository,
          flashskyaiExecutablePath: _flashskyaiExecutablePath?.call(),
        );
  }

  String get catalogPath => _storage.paths.providerConfigDir;

  void beginCredentialLogin(String providerId) {
    emit(
      state
          .copyWith(clearCredentialLogin: true)
          .copyWith(credentialLoginProviderId: providerId),
    );
  }

  void reportCredentialLoginProgress(CredentialLoginProgress progress) {
    emit(
      state.copyWith(
        credentialLoginDeviceCode: progress.deviceCode,
        credentialLoginVerificationUri: progress.verificationUri?.toString(),
      ),
    );
  }

  void clearCredentialLoginProgress() {
    if (isClosed) return;
    emit(state.copyWith(clearCredentialLogin: true));
  }

  Future<void> reopenCredentialLoginBrowser() async {
    final raw = state.credentialLoginVerificationUri?.trim() ?? '';
    final uri = Uri.tryParse(raw);
    if (uri == null || _openCredentialLoginUrl == null) return;
    await _openCredentialLoginUrl(uri);
  }

  Future<void> load({bool reconcileCredentials = true}) async {
    final sw = Stopwatch()..start();
    emit(state.copyWith(isLoading: true, statusMessage: ''));
    final byCli = <AgentId, List<AppProviderConfig>>{};
    final selectedByCli = Map<AgentId, String?>.from(
      state.selectedProviderIdByCli,
    );
    final loaded = await Future.wait(
      AppAgentRegistry.instance.builtInIds.map((cli) async {
        final providers = await _repository.loadProviders(
          cli,
          reconcileCredentials: reconcileCredentials,
        );
        return (cli, providers);
      }),
    );
    for (final (cli, providers) in loaded) {
      byCli[cli] = providers;
      final selected = selectedByCli[cli];
      selectedByCli[cli] =
          selected != null && providers.any((p) => p.id == selected)
          ? selected
          : providers.firstOrNull?.id;
    }
    emit(
      state.copyWith(
        providersByCli: byCli,
        selectedProviderIdByCli: selectedByCli,
        isLoading: false,
        statusMessage: (byCli[state.selectedCli] ?? const []).isEmpty
            ? 'No providers yet.'
            : 'Ready.',
      ),
    );
    appLogger.i(
      '[boot] AppProviderCubit load done +${sw.elapsedMilliseconds}ms '
      'reconcile=$reconcileCredentials',
    );
  }

  /// Refreshes credential status for catalogs already in memory (background).
  Future<void> reconcileCredentials() async {
    if (state.providersByCli.isEmpty) return;
    final sw = Stopwatch()..start();
    final byCli = Map<AgentId, List<AppProviderConfig>>.from(
      state.providersByCli,
    );
    final reconciled = await Future.wait(
      AppAgentRegistry.instance.builtInIds.map((cli) async {
        final current = byCli[cli];
        if (current == null) return (cli, current);
        final providers = await _repository.reconcileProviders(cli, current);
        return (cli, providers);
      }),
    );
    var changed = false;
    for (final (cli, providers) in reconciled) {
      if (profilesEqual(byCli[cli], providers)) continue;
      changed = true;
      if (providers != null) {
        byCli[cli] = providers;
      }
    }
    if (!changed) {
      appLogger.i(
        '[boot] AppProviderCubit reconcileCredentials +${sw.elapsedMilliseconds}ms unchanged',
      );
      return;
    }
    emit(state.copyWith(providersByCli: byCli));
    appLogger.i(
      '[boot] AppProviderCubit reconcileCredentials +${sw.elapsedMilliseconds}ms updated',
    );
  }

  static bool profilesEqual(
    List<AppProviderConfig>? a,
    List<AppProviderConfig>? b,
  ) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
      if (a[i].credentialStatus != b[i].credentialStatus) return false;
      if (a[i].credentialUpdatedAt != b[i].credentialUpdatedAt) return false;
    }
    return true;
  }

  Future<void> setSelectedCli(AgentId cli) async {
    if (cli == state.selectedCli && state.providersByCli.containsKey(cli)) {
      return;
    }
    var byCli = state.providersByCli;
    var selectedByCli = state.selectedProviderIdByCli;
    if (!byCli.containsKey(cli)) {
      final providers = await _repository.loadProviders(cli);
      byCli = {...byCli, cli: providers};
      selectedByCli = {
        ...selectedByCli,
        cli:
            selectedByCli[cli] != null &&
                providers.any((p) => p.id == selectedByCli[cli])
            ? selectedByCli[cli]
            : providers.firstOrNull?.id,
      };
    }
    emit(
      state.copyWith(
        selectedCli: cli,
        providersByCli: byCli,
        selectedProviderIdByCli: selectedByCli,
      ),
    );
  }

  void selectProvider(String id) {
    if (!state.providers.any((p) => p.id == id)) return;
    emit(
      state.copyWith(
        selectedProviderIdByCli: {
          ...state.selectedProviderIdByCli,
          state.selectedCli: id,
        },
      ),
    );
  }

  Future<bool> upsertProvider(
    AppProviderConfig provider, {
    bool captureVaultCredentials = false,
  }) async {
    final cli = provider.cli;
    final legacyCli = legacyCliOf(cli);
    final trimmedId = provider.id.trim();
    if (trimmedId.isEmpty) return false;
    // Cycle guard: a provider's credentialLink must not target a managed
    // entry whose credential source links back at this provider (spec).
    // Ids are per-CLI catalogs, so both the CLI and the provider id must
    // match for a true cycle.
    final link = provider.credentialLink.trim();
    if (link.isNotEmpty) {
      final managedRepo = _managedProviderRepository;
      if (managedRepo != null) {
        final entries = await managedRepo.load();
        final entry = entries.where((e) => e.id == link).firstOrNull;
        final backLink = entry == null
            ? null
            : managedProviderLinkSourceOf(
                entry.endpointConfig.credentialSource,
              );
        if (backLink != null &&
            backLink.cli == cli &&
            backLink.providerId == trimmedId) {
          return false;
        }
      }
    }
    final capture = _vaultCapture;
    VaultCaptureResult? captured;
    var effectiveLink = provider.credentialLink.trim();
    var effectiveApiKey = provider.apiKey;
    // Managed links resolve their secret into apiKey in memory; probe and
    // binding upserts must never rewrite them into a vault link.
    final linkIsVault = VaultRef.parse(effectiveLink) is VaultEntryRef;
    final linkIsManaged = effectiveLink.isNotEmpty && !linkIsVault;
    if (captureVaultCredentials &&
        capture != null &&
        !linkIsManaged &&
        (linkIsVault || provider.apiKey.isNotEmpty)) {
      try {
        final unlock = _ensureVaultUnlocked;
        if (unlock != null && !await unlock()) return false;
        captured = await capture.captureProvider(
          provider,
          apiKey: provider.apiKey.isEmpty ? null : provider.apiKey,
        );
        effectiveLink = VaultEntryRef(captured.entryId).link;
        effectiveApiKey = '';
      } on Object catch (error, stackTrace) {
        appLogger.w(
          'Vault provider capture failed for ${provider.id}',
          error: error,
          stackTrace: stackTrace,
        );
        return false;
      }
    }
    final current =
        state.providersByCli[cli] ?? await _repository.loadProviders(cli);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final existing = current.where((p) => p.id == trimmedId).firstOrNull;
    if (!captureVaultCredentials &&
        existing != null &&
        existing.credentialLink.trim().isNotEmpty &&
        provider.credentialLink.trim() != existing.credentialLink.trim()) {
      // A background update (provider-link janitor, probe) that drops a link
      // must never persist the resolved secret as plaintext.
      effectiveApiKey = '';
    }
    final normalizedConfig =
        CliToolRegistry.builtIn()
            .capability<ProviderCapability>(legacyCli)
            ?.normalizeConfig(providerId: trimmedId, config: provider.config) ??
        provider.config;
    // A form draft never probes credentials: saving it (e.g. Save after a
    // successful login inside the add form) must not clobber the probed
    // ready state of the existing row. Probe-driven updates always carry a
    // status or timestamp (withCredentialProbe), so they pass through.
    final keepProbedCredentials =
        existing != null &&
        existing.credentialStatus == 'ready' &&
        provider.credentialStatus == 'missing' &&
        provider.credentialUpdatedAt == 0;
    final next = provider.copyWith(
      id: trimmedId,
      cli: cli,
      name: provider.name.trim(),
      config: normalizedConfig,
      credentialLink: effectiveLink,
      apiKey: effectiveApiKey,
      createdAt:
          existing?.createdAt ??
          (provider.createdAt > 0 ? provider.createdAt : now),
      updatedAt: now,
      credentialStatus: keepProbedCredentials
          ? existing.credentialStatus
          : null,
      credentialUpdatedAt: keepProbedCredentials
          ? existing.credentialUpdatedAt
          : null,
    );
    final list = [
      for (final p in current)
        if (p.id != trimmedId) p,
      next,
    ]..sort((a, b) => a.name.compareTo(b.name));
    try {
      await _repository.saveProviders(cli, list);
    } on Object {
      final result = captured;
      if (result != null) {
        try {
          await capture?.rollback(result);
        } on Object {
          // Preserve the catalog error; a later cleanup can remove orphans.
        }
      }
      rethrow;
    }
    emit(
      state.copyWith(
        selectedCli: cli,
        providersByCli: {...state.providersByCli, cli: list},
        selectedProviderIdByCli: {
          ...state.selectedProviderIdByCli,
          cli: trimmedId,
        },
        statusMessage: 'Saved ${next.name}.',
      ),
    );
    return true;
  }

  Future<void> deleteProvider(String id) async {
    final cli = state.selectedCli;
    final target = state.providers.where((p) => p.id == id).firstOrNull;
    final removeEntry =
        target != null &&
        VaultRef.parse(target.credentialLink) is VaultEntryRef;
    if (removeEntry) {
      final unlock = _ensureVaultUnlocked;
      if (unlock != null && !await unlock()) return;
    }
    final list = state.providers
        .where((p) => p.id != id)
        .toList(growable: false);
    // Persist the catalog first: if this fails, the credential must survive.
    await _repository.saveProviders(cli, list);
    if (removeEntry) {
      try {
        await _vaultCapture?.deleteOwner(
          vaultOwnerKindAppProvider,
          '${cli.value}:${id.trim()}',
        );
      } on Object catch (error, stackTrace) {
        appLogger.w(
          'Vault entry cleanup failed for provider $id',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    final selectedStillExists = list.any((p) => p.id == state.selectedId);
    final nextSelected = selectedStillExists
        ? state.selectedId
        : list.firstOrNull?.id;
    emit(
      state.copyWith(
        providersByCli: {...state.providersByCli, cli: list},
        selectedProviderIdByCli: {
          ...state.selectedProviderIdByCli,
          cli: nextSelected,
        },
        statusMessage: 'Provider removed.',
      ),
    );
  }

  /// Providers for [cli], loading from the repository on first access.
  Future<List<AppProviderConfig>> loadProvidersFor(AgentId cli) async =>
      state.providersByCli[cli] ?? await _repository.loadProviders(cli);

  /// Removes one provider row for an explicit CLI (unlike [deleteProvider],
  /// which operates on the currently selected CLI).
  Future<void> removeProviderRow(AgentId cli, String providerId) async {
    final trimmed = providerId.trim();
    if (trimmed.isEmpty) return;
    final current = await loadProvidersFor(cli);
    final filtered = current.where((p) => p.id != trimmed).toList();
    if (filtered.length == current.length) return;
    final target = current.where((p) => p.id == trimmed).firstOrNull;
    final removeEntry =
        target != null &&
        VaultRef.parse(target.credentialLink) is VaultEntryRef;
    // Persist the catalog first: if this fails, the credential must survive.
    await _repository.saveProviders(cli, filtered);
    // Programmatic removal: drop the vault entry best-effort so a failure to
    // delete it never keeps the row around as an orphan.
    if (removeEntry) {
      try {
        await _vaultCapture?.deleteOwner(
          vaultOwnerKindAppProvider,
          '${cli.value}:$trimmed',
        );
      } on Object catch (error, stackTrace) {
        appLogger.w(
          'Vault entry cleanup failed for provider $trimmed',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    emit(
      state.copyWith(
        providersByCli: {...state.providersByCli, cli: filtered},
        selectedProviderIdByCli: {
          ...state.selectedProviderIdByCli,
          cli: filtered.any((p) => p.id == state.selectedProviderIdByCli[cli])
              ? state.selectedProviderIdByCli[cli]
              : filtered.firstOrNull?.id,
        },
        statusMessage: 'Provider removed.',
      ),
    );
  }

  Future<CredentialActionResult> runProviderCredentialAction({
    required AppProviderConfig provider,
    required ProviderCredentialActionKind kind,
    String? pickedPath,
    bool replace = false,
    String? homeDirectory,
  }) async {
    final legacyCli = legacyCliOf(provider.cli);
    final capability = CliToolRegistry.builtIn().capability<ProviderCapability>(
      legacyCli,
    );
    if (capability == null || !capability.appliesTo(provider)) {
      return CredentialActionResult.unsupported();
    }

    await upsertProvider(provider);
    final isLogin = kind == ProviderCredentialActionKind.login;
    if (isLogin) {
      beginCredentialLogin(provider.id);
    }
    try {
      final result = await capability.execute(
        providerId: provider.id,
        kind: kind,
        input: ProviderCredentialActionInput(
          provider: provider,
          pickedPath: pickedPath,
          replace: replace,
          homeDirectory: homeDirectory ?? _storage.home,
        ),
      );
      if (!result.ok) {
        await _refreshCredentialStatus(provider.cli, provider.id);
        return result;
      }
      final refreshed = await _refreshCredentialStatus(
        provider.cli,
        provider.id,
      );
      if (!refreshed) {
        return CredentialActionResult.failure(
          const CredentialActionFailure(
            code: CredentialActionFailureCode.statusRefreshFailed,
          ),
        );
      }
      return CredentialActionResult.success;
    } finally {
      if (isLogin) clearCredentialLoginProgress();
    }
  }

  Future<bool> setProviderCredentialBinding(
    AppProviderConfig provider,
    CredentialBindingKind binding,
  ) async {
    final capability = CliToolRegistry.builtIn().capability<ProviderCapability>(
      legacyCliOf(provider.cli),
    );
    if (capability == null || !capability.supportsCredentialBinding) {
      return false;
    }
    final updated = provider.copyWith(
      config: capability.withBinding(provider.config, binding),
    );
    return upsertProvider(updated);
  }

  Future<bool> loginClaudeOfficialProvider(String providerId) async {
    final provider = state.providers
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    return runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.login,
    ).then((result) => result.ok);
  }

  Future<bool> importClaudeCredentialsFromGlobal(
    String providerId, {
    bool replace = false,
  }) async {
    final provider = state.providers
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    return runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.importGlobal,
      replace: replace,
    ).then((result) => result.ok);
  }

  Future<bool> importClaudeCredentialsFromFile(
    String providerId,
    String path, {
    bool replace = false,
  }) async {
    final provider = state.providers
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    return runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.importFile,
      pickedPath: path,
      replace: replace,
    ).then((result) => result.ok);
  }

  Future<bool> revokeClaudeOfficialProvider(String providerId) async {
    final provider = state.providers
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    return runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.revoke,
    ).then((result) => result.ok);
  }

  Future<bool> loginCursorProvider(String providerId) async {
    final provider = state
        .providersFor(const AgentId('cursor'))
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    return runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.login,
    ).then((result) => result.ok);
  }

  Future<bool> importCursorCredentialsFromGlobal(
    String providerId, {
    bool replace = false,
  }) async {
    final provider = state
        .providersFor(const AgentId('cursor'))
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    return runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.importGlobal,
      replace: replace,
    ).then((result) => result.ok);
  }

  Future<bool> importCursorCredentialsFromDirectory(
    String providerId,
    String sourceCursorDir, {
    bool replace = false,
  }) async {
    final provider = state
        .providersFor(const AgentId('cursor'))
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    return runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.importDirectory,
      pickedPath: sourceCursorDir,
      replace: replace,
    ).then((result) => result.ok);
  }

  Future<bool> importCursorAuthJsonFile(
    String providerId,
    String sourceAuthJsonPath, {
    bool replace = false,
  }) async {
    final provider = state
        .providersFor(const AgentId('cursor'))
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    return runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.importDirectory,
      pickedPath: sourceAuthJsonPath,
      replace: replace,
    ).then((result) => result.ok);
  }

  Future<bool> revokeCursorProvider(String providerId) async {
    final provider = state
        .providersFor(const AgentId('cursor'))
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    return runProviderCredentialAction(
      provider: provider,
      kind: ProviderCredentialActionKind.revoke,
    ).then((result) => result.ok);
  }

  Future<bool> _refreshCredentialStatus(AgentId cli, String providerId) async {
    final capability = CliToolRegistry.builtIn().capability<ProviderCapability>(
      legacyCliOf(cli),
    );
    if (capability == null) return false;
    final provider = state
        .providersFor(cli)
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return false;
    final probe = await capability.probe(provider);
    return upsertProvider(provider.withCredentialProbe(probe));
  }

  Future<ProviderImportResult> importFromExternal() async {
    final cli = state.selectedCli;
    emit(state.copyWith(isLoading: true, statusMessage: ''));
    final result = await _importServiceForRequest().importForCli(
      legacyCliOf(cli),
      onlyIfEmpty: false,
    );
    await _reloadProvidersAfterImport(
      statusMessage: _importStatusMessage(result),
    );
    return result;
  }

  /// Imports providers for every CLI that exposes a provider catalog.
  Future<List<ProviderImportResult>> importAllFromExternal() async {
    emit(state.copyWith(isLoading: true, statusMessage: ''));
    final results = await _importServiceForRequest().importAllCatalogClis(
      onlyIfEmpty: false,
    );
    await _reloadProvidersAfterImport(
      statusMessage: _importAllStatusMessage(results),
    );
    return results;
  }

  Future<void> _reloadProvidersAfterImport({
    required String statusMessage,
  }) async {
    final byCli = <AgentId, List<AppProviderConfig>>{};
    final selectedByCli = Map<AgentId, String?>.from(
      state.selectedProviderIdByCli,
    );
    for (final item in AppAgentRegistry.instance.builtInIds) {
      final providers = await _repository.loadProviders(
        item,
        importCredentialsFromGlobal: true,
      );
      byCli[item] = providers;
      final selected = selectedByCli[item];
      selectedByCli[item] =
          selected != null && providers.any((p) => p.id == selected)
          ? selected
          : providers.firstOrNull?.id;
    }

    emit(
      state.copyWith(
        providersByCli: byCli,
        selectedProviderIdByCli: selectedByCli,
        isLoading: false,
        statusMessage: statusMessage,
      ),
    );
  }

  LlmConfig flashskyaiLlmConfigFor(AppProviderConfig provider) {
    return _generator.buildFlashskyaiLlmConfig(provider);
  }

  Future<void> updateFlashskyaiModels(
    String providerId,
    Map<String, LlmModelConfig> models,
  ) async {
    final provider = state
        .providersFor(const AgentId('flashskyai'))
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (provider == null) return;
    final modelsJson = {
      for (final entry in models.entries) entry.key: entry.value.toJson(),
    };
    final updated = provider.copyWith(
      config: {...provider.config, 'models': modelsJson},
    );
    await upsertProvider(updated);
  }

  static String slugifyId(String name) {
    final slug = name
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return slug.isEmpty ? 'provider' : slug;
  }

  /// Stable catalog id for a new provider row (display [name] does not drive id).
  static String prospectiveIdForNewProvider({
    required String presetId,
    required Iterable<AppProviderPreset> presets,
    required String displayName,
    required Iterable<String> existingIds,
  }) {
    if (presetId.trim().isNotEmpty && presetId != 'custom') {
      AppProviderPreset? preset;
      for (final candidate in presets) {
        if (candidate.id == presetId) {
          preset = candidate;
          break;
        }
      }
      final base = preset?.id.trim().isNotEmpty == true
          ? preset!.id.trim()
          : 'provider';
      return uniqueId(base, existingIds);
    }
    final fromName = slugifyId(displayName);
    return uniqueId(fromName.isEmpty ? 'provider' : fromName, existingIds);
  }

  static String uniqueId(String base, Iterable<String> existing) {
    var candidate = base;
    var i = 2;
    while (existing.contains(candidate)) {
      candidate = '$base-$i';
      i++;
    }
    return candidate;
  }

  static String _importStatusMessage(ProviderImportResult result) {
    final changed = result.added + result.updated;
    if (changed == 0 && result.mirroredToFlashskyai == 0) {
      return 'No providers imported.';
    }
    return 'Imported $changed providers'
        '${result.mirroredToFlashskyai > 0 ? ', mirrored ${result.mirroredToFlashskyai} to FlashskyAI' : ''}.';
  }

  static String _importAllStatusMessage(List<ProviderImportResult> results) {
    final changed = results.fold<int>(0, (sum, r) => sum + r.added + r.updated);
    final mirrored = results.fold<int>(
      0,
      (sum, r) => sum + r.mirroredToFlashskyai,
    );
    if (changed == 0 && mirrored == 0) {
      return 'No providers imported.';
    }
    return 'Imported $changed providers'
        '${mirrored > 0 ? ', mirrored $mirrored to FlashskyAI' : ''}.';
  }
}
