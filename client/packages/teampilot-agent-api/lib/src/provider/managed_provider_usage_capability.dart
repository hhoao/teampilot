import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show AgentWritableFileSystem;

import '../agent_capability.dart';
import '../models/app_provider_config.dart';
import 'usage/managed_provider_preset.dart';
import 'usage/managed_provider_usage_query.dart';

/// Reads a provider row's CLI login material (OAuth/session files) so a
/// managed-provider entry can query usage with it.
///
/// The files live under `<basePath>/providers/<cli>/<rowId>/`, which the row's
/// isolated HOME already owns. Implementations never touch the network.
abstract interface class ManagedProviderCliCredentialReader {
  Future<ProviderCredentialScope?> read({
    required AgentWritableFileSystem fs,
    required String basePath,
    required AppProviderConfig row,
  });
}

/// Everything an agent package contributes to the balance & usage feature:
/// its presets, the query engines those presets name, and (optionally) the
/// reader that turns its CLI login files into query credentials.
abstract interface class ManagedProviderUsageCapability
    implements AgentCapability {
  List<ManagedProviderPreset> get presets;

  /// Engines keyed by [ManagedProviderUsageQuery.id]. An id shared across
  /// packages (for example `http-json`) is deduplicated by the catalog.
  List<ManagedProviderUsageQuery> get queries;

  /// Null when this CLI has no queryable login of its own.
  ManagedProviderCliCredentialReader? get credentialReader;
}
