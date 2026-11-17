import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'team_config.dart';

/// The default agent identity, usable as a default parameter value.
///
/// Tied to the generated `AgentManifest(defaultId:)` via the contract test in
/// `app_agent_registry_test.dart`; that test is what keeps the two in sync.
const AgentId kDefaultAgentId = AgentId('claude');

/// Normalizes a persisted agent identity (trim + lowercase) and parses it as an
/// [AgentId], or returns `null` when the raw value is empty or malformed.
///
/// Persistence stores identities as plain strings (`'claude'`, `'qoder-cn'`), so
/// decoding must stay tolerant of capitalization and surrounding whitespace.
/// `AgentId.isValid` only checks the character set, NOT registry membership: a
/// well-formed but unregistered identity (e.g. `'future-agent'`) is returned as
/// a valid [AgentId] rather than rejected. Callers that must reject unknown
/// identities should check `CliToolRegistry.tryGet` on the result.
AgentId? tryDecodeAgentId(Object? raw) {
  final trimmed = raw?.toString().trim().toLowerCase() ?? '';
  if (trimmed.isEmpty) return null;
  final id = AgentId(kLegacyAgentIdAliases[trimmed] ?? trimmed);
  return id.isValid ? id : null;
}

/// Decodes a persisted agent identity, falling back to [fallback] **only** for
/// missing or malformed (character-invalid) values.
///
/// An unknown-but-well-formed identity is kept verbatim rather than snapped to
/// the default, so a newer build's agent name survives a round trip through an
/// older build. See the double-track decode contract test in
/// `agent_identity_test.dart`.
AgentId decodeAgentId(Object? raw, {required String fallback}) =>
    tryDecodeAgentId(raw) ?? AgentId(fallback);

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

/// The canonical [AgentId] of any [AgentIdentityRef].
///
/// Lets an [AgentIdentityRef] read `.agentId` (e.g. passing it to AgentId-keyed
/// repositories) without an explicit `AgentId(ref.value)` at every call site.
extension AgentIdentityRefAgentId on AgentIdentityRef {
  AgentId get agentId => AgentId(value);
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
