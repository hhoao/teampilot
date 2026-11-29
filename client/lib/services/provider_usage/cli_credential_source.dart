import '../../models/managed_provider.dart';
import '../cli/agent_capability_catalog.dart';
import 'managed_provider_cli_binding.dart';
import 'managed_provider_usage_adapter.dart';

/// Reads CLI-owned authentication for `cli:<id>` credential sources.
///
/// Implementations may use OAuth sessions, a platform credential store, or a
/// remote runtime. They must not read CLI provider configuration files.
abstract interface class OfficialSubscriptionAuthReader {
  Future<ProviderCredentialScope?> read(ManagedProvider provider);
}

class CliCredentialSourceResolver {
  CliCredentialSourceResolver({
    required this.readers,
    required AgentCapabilityCatalog registry,
  }) : _binding = ManagedProviderCliBinding(registry: registry);

  final Map<String, OfficialSubscriptionAuthReader> readers;
  final ManagedProviderCliBinding _binding;

  Future<ProviderCredentialScope> read(String source) async {
    const prefix = 'cli:';
    if (!source.startsWith(prefix)) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.missingCredential,
      );
    }
    final rowId = source.substring(prefix.length).trim();
    if (rowId.isEmpty) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.missingCredential,
      );
    }
    // Readers are keyed by CLI value; only per-entry row ids
    // (`<cli>-mp-<id>`) resolve through their CLI's reader, which reads the
    // isolated `providers/<cli>/<rowId>/` directory. Legacy ids resolve to
    // no reader (missingCredential).
    final cli = _binding.cliForCredentialSource(source);
    final reader = cli == null ? null : readers[cli.value];
    if (reader == null) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.missingCredential,
      );
    }
    final dummy = ManagedProvider(
      id: rowId,
      name: rowId,
      kind: ManagedProviderKind.subscriptionQuota,
      adapterId: 'http-json',
    );
    final scope = await reader.read(dummy);
    if (scope == null || scope.isEmpty) {
      throw const ManagedProviderUsageQueryError(
        ManagedProviderUsageQueryErrorCode.missingCredential,
      );
    }
    return scope;
  }
}
