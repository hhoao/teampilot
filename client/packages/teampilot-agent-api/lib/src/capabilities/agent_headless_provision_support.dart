import 'dart:convert';

import '../agent_host_environment.dart';
import '../agent_ports.dart';

/// Port-based headless provisioning helpers (Spec 11 §89.55).
///
/// New CLI moves use this mixin; the legacy `HeadlessProvisionSupport` in the
/// app keeps the concrete `HomeStorage`/repository types until its last user
/// migrates.
mixin AgentHeadlessProvisionSupport {
  AgentHostEnvironment get environment;

  AgentHomeStorage? get storage;

  /// Provider catalog; headless provisioning that resolves a provider needs it.
  AppProviderCatalog? get providerCatalog;

  AgentHomeStorage get homeStorage =>
      storage ??
      (throw StateError(
        'Headless capability was constructed without AgentHomeStorage; storage '
        'use requires the registry configured with CliBootstrap(storage: …).',
      ));

  AgentWritableFileSystem get fs => homeStorage.fs;

  String get basePath => homeStorage.rootPath;

  String get home => homeStorage.home;

  AppProviderCatalog get repository =>
      providerCatalog ?? environment.providerCatalogOf(homeStorage);

  Future<void> writeJson(String path, Map<String, Object?> value) async {
    await fs.atomicWrite(
      path,
      const JsonEncoder.withIndent('  ').convert(value),
    );
  }

  Future<Map<String, Object?>> readJsonMap(String path) async {
    final raw = await fs.readString(path);
    if (raw == null || raw.trim().isEmpty) return <String, Object?>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((key, value) => MapEntry(key.toString(), value));
      }
    } on FormatException {
      // Fall through to empty map.
    }
    return <String, Object?>{};
  }
}
