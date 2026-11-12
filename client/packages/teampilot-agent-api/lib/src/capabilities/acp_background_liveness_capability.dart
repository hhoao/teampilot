import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../agent_ports.dart';

/// Optional ACP capability: the agent leaves on-disk evidence of out-of-turn
/// work that the background watch can poll.
///
/// The ACP wire goes silent after `end_turn`, so a lease armed when a tool call
/// reported `isBackground: true` would otherwise sit until the watch window
/// closes — long after the shell / child agent actually finished. Reading the
/// agent's own metadata clears the signal as soon as the work is really gone.
abstract interface class AcpBackgroundLivenessCapability
    implements AgentCapability {
  /// Builds a liveness probe for [sessionId]'s out-of-turn work, or null when
  /// this CLI keeps no evidence the app can read.
  AcpBackgroundLivenessProbe? createBackgroundLivenessProbe({
    required AgentFileSystem fs,
    required String sessionToolDir,
    required String sessionId,
  });
}
