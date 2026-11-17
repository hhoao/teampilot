import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../hook/hook_entry.dart';
import '../agent_status/member_agent_status_endpoint.dart';

/// Session-scoped context supplied while a CLI contributes its runtime hooks.
///
/// This is deliberately control-plane data only: capabilities return
/// [HookEntry] values and existing hook writers materialize them.
final class RuntimeEventHookContext {
  const RuntimeEventHookContext({
    required this.endpoint,
    required this.memberId,
  });

  final MemberAgentStatusEndpoint endpoint;
  final String memberId;
}

/// Translates a CLI's native runtime payloads and contributes native hooks.
abstract interface class RuntimeEventCapability implements AgentCapability {
  RuntimeEventEnvelopeDraft? normalizeRuntimeEvent(
    Map<String, Object?> raw,
    RuntimeSeatKey seat,
    DateTime occurredAt,
  );

  RuntimeCorrelationStrength get promptCorrelationStrength;

  List<HookEntry> managedHookEntries(RuntimeEventHookContext context);
}
