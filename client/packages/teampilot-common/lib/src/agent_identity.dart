import 'agent_id.dart';

/// Legacy spellings of an identity that older builds could persist.
///
/// `qoder-cn` is the only identity whose canonical form differs from its enum
/// name, so data written as `qoderCn`, `qoder_cn` or `qodercn` must still
/// resolve instead of becoming a distinct, unknown identity.
const Map<String, String> kLegacyAgentIdAliases = {
  'qodercn': 'qoder-cn',
  'qoder_cn': 'qoder-cn',
};

/// The default agent identity, usable as a default parameter value.
///
/// Tied to the generated `AgentManifest(defaultId:)` by a contract test in the
/// app (`app_agent_registry_test.dart`); that test keeps the two in sync.
const AgentId kDefaultAgentId = AgentId('claude');

/// Normalizes a persisted agent identity (trim + lowercase) and parses it as an
/// [AgentId], or returns `null` when the raw value is empty or malformed.
///
/// Persistence stores identities as plain strings (`'claude'`, `'qoder-cn'`), so
/// decoding must stay tolerant of capitalization and surrounding whitespace.
/// [AgentId.isValid] only checks the character set, NOT registry membership: a
/// well-formed but unregistered identity is returned as a valid [AgentId].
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
/// older build.
AgentId decodeAgentId(Object? raw, {required String fallback}) =>
    tryDecodeAgentId(raw) ?? AgentId(fallback);
