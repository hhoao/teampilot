import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../cubits/managed_provider_cubit.dart';
import 'managed_provider_catalog.dart';

/// Creates and retires the balance & usage entries that track an app-provider
/// row.
///
/// An agent package declares the association on its preset
/// (`appProviderPresetIds`); the app only matches and binds. Entries are
/// created bound to the saved row's id, so duplicates (`claude-official-2`)
/// each get their own usage entry, and they are retired with that row.
class ManagedProviderProvisioner {
  ManagedProviderProvisioner({
    required ManagedProviderCatalog catalog,
    required ManagedProviderCubit cubit,
    DateTime Function()? now,
  }) : _catalog = catalog,
       _cubit = cubit,
       _now = now ?? DateTime.now;

  final ManagedProviderCatalog _catalog;
  final ManagedProviderCubit _cubit;
  final DateTime Function() _now;

  /// Creates any missing entries for [savedRow], keyed by the app-provider
  /// preset id the row was created from. Existing bindings are left untouched.
  Future<void> provisionForSavedProvider({
    required String appProviderPresetId,
    required AppProviderConfig savedRow,
  }) async {
    final presets = _catalog.presetsForAppProviderPreset(appProviderPresetId);
    if (presets.isEmpty) return;
    final existing = _cubit.state.providers;
    for (final preset in presets) {
      if (existing.any((entry) => _bindsTo(entry, savedRow))) continue;
      final id = '${preset.id}-${savedRow.id}';
      if (existing.any((entry) => entry.id == id)) continue;
      final template = preset.template;
      final now = _now().millisecondsSinceEpoch;
      final entry = ManagedProvider(
        id: id,
        name: savedRow.name.trim().isEmpty ? template.name : savedRow.name,
        brand: template.brand,
        websiteUrl: template.websiteUrl,
        kind: template.kind,
        queryId: template.queryId,
        credentialSource: _bindSource(template.credentialSource, savedRow),
        endpointConfig: template.endpointConfig,
        displayConfig: template.displayConfig,
        enabled: template.enabled,
        createdAt: now,
        updatedAt: now,
      );
      await _cubit.upsert(entry);
    }
  }

  /// Deletes the entries that read from a provider row that no longer exists.
  Future<void> retireForDeletedRow({
    required AgentId deletedCli,
    required String deletedRowId,
  }) async {
    final trimmed = deletedRowId.trim();
    if (trimmed.isEmpty) return;
    final bound = _cubit.state.providers
        .where((entry) {
          return switch (entry.credentialSource) {
            ManagedProviderCliLogin(:final cli, :final rowId) =>
              cli == deletedCli && rowId == trimmed,
            ManagedProviderLinkedProvider(:final cli, :final providerId) =>
              cli == deletedCli && providerId == trimmed,
            ManagedProviderOwnSecret() => false,
          };
        })
        .map((entry) => entry.id)
        .toList(growable: false);
    for (final id in bound) {
      await _cubit.delete(id);
    }
  }

  static bool _bindsTo(ManagedProvider entry, AppProviderConfig row) {
    return switch (entry.credentialSource) {
      ManagedProviderCliLogin(:final cli, :final rowId) =>
        cli == row.cli && rowId == row.id,
      ManagedProviderLinkedProvider(:final cli, :final providerId) =>
        cli == row.cli && providerId == row.id,
      ManagedProviderOwnSecret() => false,
    };
  }

  static ManagedProviderCredentialSource _bindSource(
    ManagedProviderCredentialSource template,
    AppProviderConfig row,
  ) {
    switch (template) {
      case ManagedProviderCliLogin():
        return ManagedProviderCliLogin(cli: row.cli, rowId: row.id);
      case ManagedProviderLinkedProvider():
        return ManagedProviderLinkedProvider(cli: row.cli, providerId: row.id);
      case ManagedProviderOwnSecret():
        // A preset that carries no CLI login reads the saved row's API key,
        // so the auto-created entry links to that row instead of owning a
        // copy of the secret.
        return ManagedProviderLinkedProvider(cli: row.cli, providerId: row.id);
    }
  }
}
