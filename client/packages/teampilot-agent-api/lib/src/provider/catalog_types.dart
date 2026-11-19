import 'package:flutter/foundation.dart';

import '../agent_ports.dart';
import '../models/app_provider_config.dart';

/// Providers discovered from the user's global CLI install.
class ProviderCatalogSnapshot {
  const ProviderCatalogSnapshot({
    this.providers = const [],
    this.sources = const [],
    this.mirrorToFlashskyai = false,
  });

  final List<AppProviderConfig> providers;
  final List<String> sources;

  /// When true, [ProviderImportService] mirrors new ids into the flashskyai catalog.
  final bool mirrorToFlashskyai;
}

/// Inputs for scanning live CLI config on the user's machine.
class ProviderCatalogLoadContext {
  const ProviderCatalogLoadContext({
    required this.fs,
    required this.homeDirectory,
    this.cwd = '',
    this.usePosixPaths = true,
    this.flashskyaiExecutablePath,
    this.platformEnv = const {},
    this.now,
  });

  final AgentFileSystem fs;
  final String homeDirectory;
  final String cwd;
  final bool usePosixPaths;
  final String? flashskyaiExecutablePath;

  /// Platform env overrides (e.g. `APPDATA` for Windows live-import tests).
  final Map<String, String> platformEnv;

  /// Fixed timestamp for tests; defaults to UTC now in production.
  final int? now;

  int resolvedNow() => now ?? DateTime.now().toUtc().millisecondsSinceEpoch;
}

/// The menu level is labeled with [namespace] itself: it is the exact prefix
/// written into `model: "<namespace>/<model>"`, so nothing is renamed between
/// what the picker shows and what the launch writes.
@immutable
class ProviderModelGroup {
  const ProviderModelGroup({required this.namespace, required this.models});

  /// Upstream provider namespace these models are requested from.
  final String namespace;

  final List<String> models;
}

/// One composable source of built-in candidate model ids for a provider.
///
/// The provider record itself (`defaultModel` + `config['models']`) is always
/// merged on top of these by [CatalogModelCapability], so a source only
/// contributes the CLI's *built-in* knowledge (a fixed catalog, a brand list,
/// or a live `cursor-agent models` fetch). Adding a CLI = declaring its
/// [CatalogModelCapability.catalogSources].
abstract interface class ModelCatalogSource {
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  });
}
