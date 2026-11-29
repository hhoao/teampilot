import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../storage/home_storage.dart';

class ProviderImportResult {
  const ProviderImportResult({
    required this.cli,
    this.added = 0,
    this.updated = 0,
    this.skipped = 0,
    this.mirrors = const {},
    this.sources = const [],
  });

  final AgentId cli;
  final int added;
  final int updated;
  final int skipped;
  final Map<AgentId, ProviderImportMirrorResult> mirrors;
  final List<String> sources;

  int get mirrored =>
      mirrors.values.fold<int>(0, (sum, result) => sum + result.added);
  int get mirrorSkipped =>
      mirrors.values.fold<int>(0, (sum, result) => sum + result.skipped);

  bool get changed => added > 0 || updated > 0 || mirrored > 0;
}

/// Merges [ProviderCatalogSnapshot] rows into TeamPilot provider catalogs.
class ProviderImportService {
  ProviderImportService({
    required HomeStorage storage,
    AppProviderCatalog? repository,
    required String? Function(AgentId) resolveExecutable,
    required AgentCapabilityCatalog cliRegistry,
    ProviderCatalogLoadContext? catalogLoadContext,
  }) : _storage = storage,
       _repository =
           repository ?? cliRegistry.hostEnvironment.providerCatalogOf(storage),
       _resolveExecutable = resolveExecutable,
       _cliRegistry = cliRegistry,
       _catalogLoadContextOverride = catalogLoadContext;

  final HomeStorage _storage;
  final AppProviderCatalog _repository;
  final String? Function(AgentId) _resolveExecutable;
  final AgentCapabilityCatalog _cliRegistry;
  final ProviderCatalogLoadContext? _catalogLoadContextOverride;

  ProviderCatalogLoadContext get catalogLoadContext =>
      _catalogLoadContextOverride ??
      ProviderCatalogLoadContext(
        fs: _storage.fs,
        homeDirectory: _storage.home,
        cwd: _storage.cwd,
        usePosixPaths: _storage.usesPosixPaths,
        executablePaths: {
          for (final definition in _cliRegistry.all)
            if (_resolveExecutable(definition.id) case final path?)
              definition.id: path,
        },
      );

  Future<ProviderImportResult> importForCli(
    AgentId cli, {
    required bool onlyIfEmpty,
  }) async {
    final cap = _cliRegistry.capability<ProviderCapability>(cli);
    if (cap == null) {
      return ProviderImportResult(cli: cli);
    }
    final snapshot = await cap.loadFromLiveSources(catalogLoadContext);
    return applySnapshot(cli, snapshot, onlyIfEmpty: onlyIfEmpty);
  }

  Future<List<ProviderImportResult>> importAllCatalogClis({
    required bool onlyIfEmpty,
  }) async {
    final results = <ProviderImportResult>[];
    for (final def in _cliRegistry.withCapability<ProviderCapability>()) {
      results.add(await importForCli(def.id, onlyIfEmpty: onlyIfEmpty));
    }
    return results;
  }

  Future<ProviderImportResult> applySnapshot(
    AgentId cli,
    ProviderCatalogSnapshot snapshot, {
    required bool onlyIfEmpty,
  }) async {
    final existing = await _repository.loadProviders(cli);
    if (onlyIfEmpty && existing.isNotEmpty) {
      return ProviderImportResult(cli: cli, skipped: existing.length);
    }

    if (snapshot.providers.isEmpty) {
      return ProviderImportResult(cli: cli);
    }

    final currentById = {
      for (final provider in existing) provider.id: provider,
    };
    var added = 0;
    var updated = 0;
    for (final provider in snapshot.providers) {
      if (currentById.containsKey(provider.id)) {
        updated++;
      } else {
        added++;
      }
      currentById[provider.id] = provider;
    }
    await _repository.saveProviders(cli, currentById.values.toList());

    final mirrors = <AgentId, ProviderImportMirrorResult>{};
    for (final definition
        in _cliRegistry.withCapability<ProviderImportMirrorCapability>()) {
      final capability = _cliRegistry
          .capability<ProviderImportMirrorCapability>(definition.id)!;
      final mirrorResult = await capability.applyImportedRows(
        _repository,
        cli,
        snapshot.providers,
      );
      if (mirrorResult.added == 0 && mirrorResult.skipped == 0) continue;
      final previous = mirrors[capability.targetCli];
      mirrors[capability.targetCli] = ProviderImportMirrorResult(
        added: (previous?.added ?? 0) + mirrorResult.added,
        skipped: (previous?.skipped ?? 0) + mirrorResult.skipped,
      );
    }

    return ProviderImportResult(
      cli: cli,
      added: added,
      updated: updated,
      skipped: 0,
      mirrors: Map.unmodifiable(mirrors),
      sources: snapshot.sources,
    );
  }
}
