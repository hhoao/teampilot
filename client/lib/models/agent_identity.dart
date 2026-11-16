import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'team_config.dart';

/// Const form of [kDefaultCli]'s identity, usable as a default parameter value.
///
/// Mirrors `kDefaultCli` (which is a `CliTool` and therefore not const-foldable
/// into an `AgentId`); the two are kept equal by the registry contract test.
const AgentId kDefaultAgentId = AgentId('claude');

/// Normalizes a persisted agent identity (trim + lowercase) and parses it as an
/// [AgentId], or returns `null` when the raw value is empty or malformed.
///
/// Persistence stores identities as plain strings (`'claude'`, `'qoder-cn'`), so
/// decoding must stay tolerant of capitalization and surrounding whitespace.
/// `AgentId.isValid` only checks the character set, NOT registry membership: a
/// well-formed but unregistered identity (e.g. `'future-agent'`) is returned as
/// a valid [AgentId] rather than rejected. Callers that need a registered CLI
/// must go through `CliTool.tryParse` / `legacyCliOf` instead.
AgentId? tryDecodeAgentId(Object? raw) {
  final trimmed = raw?.toString().trim().toLowerCase() ?? '';
  if (trimmed.isEmpty) return null;
  final id = AgentId(kLegacyAgentIdAliases[trimmed] ?? trimmed);
  return id.isValid ? id : null;
}

/// Decodes a persisted agent identity, falling back to [fallback] **only** for
/// missing or malformed (character-invalid) values.
///
/// This is deliberately NOT equivalent to `CliTool.parse(...) ?? claude`: a
/// well-formed but unregistered identity is kept verbatim here, whereas the
/// legacy enum path collapses it to claude. See the double-track decode
/// contract test in `agent_identity_test.dart` — that divergence is a known
/// cost of the dual-track migration (design spec §50.5), not something to
/// "fix" by silently snapping to the enum.
AgentId decodeAgentId(Object? raw, {required String fallback}) =>
    tryDecodeAgentId(raw) ?? AgentId(fallback);

/// Migration bridge: the legacy enum identity as an [AgentId].
///
/// Temporary while `CliTool -> AgentId` proceeds subsystem by subsystem
/// (Spec 10.6). Delete together with [CliTool].
extension CliToolAgentId on CliTool {
  AgentId get agentId => AgentId(value);
}

/// The canonical [AgentId] of any [AgentIdentityRef].
///
/// Mirrors [CliToolAgentId] so that params widened from `CliTool` to
/// [AgentIdentityRef] can still read `.agentId` (e.g. passing it to
/// AgentId-keyed repositories) without reintroducing a `legacyCliOf` bridge.
/// For a `CliTool` receiver the more specific [CliToolAgentId] extension wins,
/// so both produce the same `AgentId(value)`.
extension AgentIdentityRefAgentId on AgentIdentityRef {
  AgentId get agentId => AgentId(value);
}

/// Migration bridge: the legacy enum for an [AgentId], or `null` when the
/// identity has no [CliTool] counterpart (not possible for the 11 built-ins,
/// but keeps the boundary total).
CliTool? cliToolOf(AgentId id) => CliTool.tryParse(id.value);

/// Migration bridge for APIs that still take [CliTool] (the legacy
/// `CliToolRegistry` capabilities).
///
/// Every built-in identity maps 1:1 today, so callers need no branch; an
/// identity without a counterpart trips an `assert` in debug builds instead of
/// being silently relabelled as [kDefaultCli]. Delete with [CliTool].
CliTool legacyCliOf(AgentId id) {
  final tool = cliToolOf(id);
  assert(
    tool != null,
    'No legacy CliTool for agent "$id". The dual-track bridge must not be used '
    'for an identity the legacy registry does not know; call the AgentId-native '
    'path instead of silently routing to ${kDefaultCli.value}.',
  );
  return tool ?? kDefaultCli;
}

/// Value-based lookup for identity-keyed maps.
///
/// `Map` lookups use the key's `==`/`hashCode`; `CliTool.==` is enum identity,
/// so a map built with `AgentId` keys misses a `CliTool` query and vice versa.
/// Discovery caches are built from registry ids (`AgentId`) while some callers
/// still hold a `CliTool`; resolve those by [AgentIdentityRef.value], which the
/// `AgentId` contract documents as the canonical key.
extension AgentIdentityMapLookup<V> on Map<AgentIdentityRef, V> {
  V? lookupByValue(AgentIdentityRef cli) {
    for (final entry in entries) {
      if (entry.key.value == cli.value) return entry.value;
    }
    return null;
  }
}
