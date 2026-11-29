import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../cli/agent_capability_catalog.dart';
import '../storage/home_storage.dart';

/// Exports home (control-plane) provider catalog + credential files for
/// opt-in push to a remote work machine.
class LocalCredentialExporter {
  LocalCredentialExporter({
    required HomeStorage storage,
    String? basePath,
    String? home,
    required AppProviderCatalog catalog,
    required AgentCapabilityCatalog registry,
  }) : _storage = storage,
       _basePathOverride = basePath,
       _homeOverride = home,
       _catalog = catalog,
       _registry = registry;

  final HomeStorage _storage;
  final String? _basePathOverride;
  final String? _homeOverride;
  final AppProviderCatalog _catalog;
  final AgentCapabilityCatalog _registry;

  String get _basePath => _basePathOverride ?? _storage.appDataRoot;
  String get _home => _homeOverride ?? _storage.home;

  Future<List<CredentialFile>> export(AgentId cli) async {
    final fs = _storage.fs;
    final files = <CredentialFile>[];

    final providersJson = await fs.readString(
      fs.pathContext.join(_basePath, 'providers', cli.value, 'providers.json'),
    );
    if (providersJson != null && providersJson.trim().isNotEmpty) {
      files.add(
        CredentialFile(relativePath: 'providers.json', content: providersJson),
      );
    }

    final providers = await _catalog.loadProviders(cli);
    for (final provider in providers) {
      final exported = await _exportCredential(cli, provider);
      if (exported != null) files.add(exported);
    }

    return files;
  }

  Future<CredentialFile?> _exportCredential(
    AgentId cli,
    AppProviderConfig provider,
  ) async {
    final cap = _registry.capability<ProviderCapability>(cli);
    if (cap == null) return null;
    return cap.exportCredential(
      fs: _storage.fs,
      basePath: _basePath,
      home: _home,
      provider: provider,
    );
  }
}
