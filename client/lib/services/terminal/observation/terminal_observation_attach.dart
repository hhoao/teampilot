import 'package:teampilot_common/agent_id.dart';

import 'package:teampilot_common/teampilot_common.dart';

/// Seat identity passed into [TerminalSession.connect] so observation modules
/// and CLI contributors can bind without the session knowing any [AgentIdentityRef] UI.
final class TerminalObservationAttach {
  const TerminalObservationAttach({
    required this.sessionId,
    required this.memberId,
    this.cli,
    this.attention,
    this.skipPermissions,
  });

  final String sessionId;
  final String memberId;
  final AgentIdentityRef? cli;
  final AgentAttentionPort? attention;
  final bool Function()? skipPermissions;
}
