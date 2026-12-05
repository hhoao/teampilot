import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'cursor_provider_credentials_service.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Cursor: probe official-account credentials on load; clean stale native dirs
/// on save.
final class CursorProviderPersistence extends ProviderPersistenceStrategy
    with CredentialProbeSupport {
  CursorProviderPersistence({
    required CursorProviderCredentialsService credentials,
    this.logger = const NoopAgentLogger(),
  }) : _credentials = credentials;

  final CursorProviderCredentialsService _credentials;

  @override
  final AgentLogger logger;

  @override
  AgentId get cli => const AgentId('cursor');

  @override
  bool appliesToProbe(AppProviderConfig provider) =>
      provider.cli == AgentId('cursor') && provider.isOfficial;

  @override
  CredentialProbeFn get credentialProbe =>
      (provider) => _credentials.probe(provider.id);

  @override
  CredentialImportFn get credentialImport =>
      (provider, {required homeDirectory, replace = false}) =>
          _credentials.importFromGlobal(
            provider.id,
            homeDirectory: homeDirectory,
            replace: replace,
          );

  @override
  Future<List<AppProviderConfig>> reconcileLoaded(
    ProviderPersistenceContext ctx,
    List<AppProviderConfig> providers,
  ) => probeOfficialCredentials(ctx, providers);

  @override
  Future<void> reconcileSaved(
    ProviderPersistenceContext ctx,
    List<AppProviderConfig> providers,
  ) => removeStaleProviderDirs(ctx, cli, providers);
}
