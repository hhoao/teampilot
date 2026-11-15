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
AgentId? tryDecodeAgentId(Object? raw) {
  final normalized = raw?.toString().trim().toLowerCase() ?? '';
  if (normalized.isEmpty) return null;
  final id = AgentId(normalized);
  return id.isValid ? id : null;
}

/// Decodes a persisted agent identity, falling back to [fallback] for missing or
/// malformed values. Mirrors the historical `CliTool.tryParse(...) ?? fallback`
/// behavior while the identity type migrates to [AgentId].
AgentId decodeAgentId(Object? raw, {required String fallback}) =>
    tryDecodeAgentId(raw) ?? AgentId(fallback);

/// Migration bridge: the legacy enum identity as an [AgentId].
///
/// Temporary while `CliTool -> AgentId` proceeds subsystem by subsystem
/// (Spec 10.6). Delete together with [CliTool].
extension CliToolAgentId on CliTool {
  AgentId get agentId => AgentId(value);
}

/// Migration bridge: the legacy enum for an [AgentId], or `null` when the
/// identity has no [CliTool] counterpart (not possible for the 11 built-ins,
/// but keeps the boundary total).
CliTool? cliToolOf(AgentId id) => CliTool.tryParse(id.value);

/// Migration bridge for APIs that still take [CliTool] (the legacy
/// `CliToolRegistry` capabilities). Falls back to [kDefaultCli] so callers need
/// no branch: every registered identity maps 1:1 today. Delete with [CliTool].
CliTool legacyCliOf(AgentId id) => cliToolOf(id) ?? kDefaultCli;
