import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'claude_official_provider.dart';
import 'claude_provider.dart';
import 'claude_provider_credentials_service.dart';

/// Claude: probe official-account credentials on load; clean stale native dirs
/// on save; materialize linked bindings to global `~/.claude`.
final class ClaudeProviderPersistence extends ProviderPersistenceStrategy
    with CredentialProbeSupport {
  ClaudeProviderPersistence({
    required ClaudeProviderCredentialsService credentials,
    this.logger = const NoopAgentLogger(),
  }) : _credentials = credentials;

  final ClaudeProviderCredentialsService _credentials;

  @override
  final AgentLogger logger;

  @override
  AgentId get cli => const AgentId('claude');

  @override
  bool appliesToProbe(AppProviderConfig provider) =>
      provider.cli == AgentId('claude') &&
      isOfficialClaudeSettings(provider.config);

  @override
  CredentialProbeFn get credentialProbe => (provider) {
    final binding = _resolveCredentialBinding(provider);
    return _credentials.probe(provider.id, binding: binding);
  };

  @override
  CredentialImportFn get credentialImport =>
      (provider, {required homeDirectory, replace = false}) {
        final binding = _resolveCredentialBinding(provider);
        return _credentials.importFromGlobal(
          provider.id,
          homeDirectory: homeDirectory,
          replace: replace || binding == CredentialBindingKind.linked,
          binding: binding,
        );
      };

  @override
  Future<List<AppProviderConfig>> reconcileLoaded(
    ProviderPersistenceContext ctx,
    List<AppProviderConfig> providers,
  ) async {
    final home = ctx.resolveHome();
    if (home.isNotEmpty) {
      await Future.wait(
        providers.map((provider) async {
          if (!appliesToProbe(provider)) return;
          if (_resolveCredentialBinding(provider) !=
              CredentialBindingKind.linked) {
            return;
          }
          await _credentials.materializeLinkedBinding(
            provider.id,
            homeDirectory: home,
            replace: true,
          );
        }),
      );
    }
    return probeOfficialCredentials(ctx, providers);
  }

  @override
  Future<List<AppProviderConfig>> importOfficialCredentialsFromGlobal(
    ProviderPersistenceContext ctx,
    List<AppProviderConfig> providers, {
    bool replace = false,
  }) async {
    final home = ctx.resolveHome();
    if (home.isEmpty) return providers;

    for (final provider in providers) {
      if (!appliesToProbe(provider)) continue;
      final binding = _resolveCredentialBinding(provider);
      if (binding == CredentialBindingKind.linked) {
        final importResult = await _credentials.importFromGlobal(
          provider.id,
          homeDirectory: home,
          replace: true,
          binding: binding,
        );
        if (!importResult.ok) {
          _logImportFailure(provider.id, importResult);
        }
        continue;
      }
      final probe = await _credentials.probe(
        provider.id,
        binding: binding,
        homeDirectory: home,
      );
      if (probe.isReady) continue;
      final importResult = await _credentials.importFromGlobal(
        provider.id,
        homeDirectory: home,
        replace: replace,
        binding: binding,
      );
      if (!importResult.ok) {
        _logImportFailure(provider.id, importResult);
      }
    }
    return providers;
  }

  @override
  Future<void> reconcileSaved(
    ProviderPersistenceContext ctx,
    List<AppProviderConfig> providers,
  ) async {
    final home = ctx.resolveHome();
    if (home.isNotEmpty) {
      for (final provider in providers) {
        if (!appliesToProbe(provider)) continue;
        if (_resolveCredentialBinding(provider) !=
            CredentialBindingKind.linked) {
          continue;
        }
        await _credentials.materializeLinkedBinding(
          provider.id,
          homeDirectory: home,
          replace: true,
        );
      }
    }
    await removeStaleProviderDirs(ctx, cli, providers);
  }

  void _logImportFailure(
    String providerId,
    CredentialActionResult importResult,
  ) {
    logger.debug(
      'Credential import failed for $providerId: '
      '${importResult.failure?.code.name}'
      '${importResult.failure?.path == null ? '' : ' (${importResult.failure!.path})'}',
    );
  }

  CredentialBindingKind _resolveCredentialBinding(AppProviderConfig provider) {
    final raw = provider.config[credentialBindingConfigKey];
    if (raw != null) return CredentialBindingKind.parse(raw);
    return const ClaudeProviderCapability().defaultBinding(provider);
  }
}
