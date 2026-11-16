import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import '../../models/app_provider_config.dart';
import '../../repositories/app_provider_repository.dart';
import '../cli/registry/capabilities/provider_capability.dart';
import '../cli/registry/cli_tool_registry.dart';
import '../storage/home_storage.dart';
import 'remote_credential_materializer.dart';

/// Exports home (control-plane) provider catalog + credential files for
/// opt-in push to a remote work machine.
class LocalCredentialExporter {
  LocalCredentialExporter({
    required HomeStorage storage,
    String? basePath,
    String? home,
  }) : _storage = storage,
       _basePathOverride = basePath,
       _homeOverride = home;

  final HomeStorage _storage;
  final String? _basePathOverride;
  final String? _homeOverride;

  String get _basePath => _basePathOverride ?? _storage.appDataRoot;
  String get _home => _homeOverride ?? _storage.home;

  Future<List<CredentialFile>> export(AgentIdentityRef cli) async {
    final fs = _storage.fs;
    final repo = AppProviderRepository(
      storage: _storage,
      basePath: _basePath,
      fs: fs,
    );
    final files = <CredentialFile>[];

    final providersJson = await fs.readString(repo.providersPath(cli.agentId));
    if (providersJson != null && providersJson.trim().isNotEmpty) {
      files.add(
        CredentialFile(relativePath: 'providers.json', content: providersJson),
      );
    }

    final providers = await repo.loadProviders(cli.agentId);
    for (final provider in providers) {
      final exported = await _exportCredential(cli, provider);
      if (exported != null) files.add(exported);
    }

    return files;
  }

  Future<CredentialFile?> _exportCredential(
    AgentIdentityRef cli,
    AppProviderConfig provider,
  ) async {
    final cap = CliToolRegistry.builtIn().capability<ProviderCapability>(cli);
    if (cap == null) return null;
    return cap.exportCredential(
      fs: _storage.fs,
      basePath: _basePath,
      home: _home,
      provider: provider,
    );
  }
}
