import 'package:teampilot_common/teampilot_common.dart';

export 'package:teampilot_common/teampilot_common.dart'
    show
        kLegacyAgentIdAliases,
        kDefaultAgentId,
        tryDecodeAgentId,
        decodeAgentId;

/// Value-based lookup for identity-keyed maps.
///
/// Discovery caches are built from registry ids while a caller may hold an
/// equal-valued id constructed elsewhere; resolve those by
/// [AgentId.value], which is the canonical key.
extension AgentIdentityMapLookup<V> on Map<AgentId, V> {
  V? lookupByValue(AgentId cli) {
    for (final entry in entries) {
      if (entry.key.value == cli.value) return entry.value;
    }
    return null;
  }
}
