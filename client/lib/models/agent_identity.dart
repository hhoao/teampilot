import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

export 'package:teampilot_common/teampilot_common.dart'
    show
        kLegacyAgentIdAliases,
        kDefaultAgentId,
        tryDecodeAgentId,
        decodeAgentId;
export 'package:teampilot_common/agent_id.dart' show AgentIdentityRefAgentId;

/// Whether [raw] names one of the bundled built-in agents.
///
/// Unlike [tryDecodeAgentId], a well-formed identity the agent bundle does not
/// know is rejected. Use this where the value's origin is a directory name or a
/// persisted cache that must only ever hold real agents.
bool isBuiltInAgentId(Object? raw) {
  // Accept an identity value as well as a persisted string: `Object?.toString()`
  // on an [AgentId] yields `AgentId(opencode)`, which would silently never match.
  final parsed = tryDecodeAgentId(raw is AgentIdentityRef ? raw.value : raw);
  if (parsed == null) return false;
  for (final id in builtInAgentIds) {
    if (id.value == parsed.value) return true;
  }
  return false;
}

/// Decodes a value the app itself produced (e.g. a dropdown item).
///
/// Unlike [decodeAgentId], an unrecognized non-empty value is a programming
/// error rather than a tolerated legacy row: silently relabelling it as the
/// default would hide a missing agent. Debug builds trip the assert; release
/// keeps the default.
AgentId decodeRegisteredAgentId(Object? raw) {
  final parsed = tryDecodeAgentId(raw);
  final known = parsed != null && isBuiltInAgentId(parsed);
  assert(
    known || raw == null || raw.toString().trim().isEmpty,
    'decodeRegisteredAgentId("$raw") matched no registered agent; falling '
    'back to ${kDefaultAgentId.value}. Add the identity to the agent bundle '
    'or use decodeAgentId() for persisted data.',
  );
  return known ? parsed : kDefaultAgentId;
}

/// Value-based lookup for identity-keyed maps.
///
/// `Map` lookups use the key's `==`/`hashCode`, and two distinct
/// [AgentIdentityRef] implementations with the same [AgentIdentityRef.value]
/// are not equal. Discovery caches are built from registry ids while a caller
/// may hold an equal-valued identity from elsewhere; resolve those by
/// [AgentIdentityRef.value], which the `AgentId` contract documents as the
/// canonical key.
extension AgentIdentityMapLookup<V> on Map<AgentIdentityRef, V> {
  V? lookupByValue(AgentIdentityRef cli) {
    for (final entry in entries) {
      if (entry.key.value == cli.value) return entry.value;
    }
    return null;
  }
}
