import '../../../io/filesystem.dart';
import '../../../ssh/ssh_member_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../mcp/teammate_bus_session_registry.dart';
import 'remote_bus_mount.dart';

/// Builds a [RemoteBusMount] for one remote member's dedicated SSH session plane.
RemoteBusMount buildRemoteBusMount({
  required SshMemberSession memberSession,
  required TeammateBusMcpGatewayPort gateway,
  required TeammateBusSessionRegistration registration,
  required Filesystem storageFs,
  required String arch,
}) {
  return RemoteBusMount(
    httpBusPort: gateway.mcpEndpoint.port,
    rawSocketPort: gateway.rawSocketPort,
    memberSession: memberSession,
    storageFs: storageFs,
    arch: arch,
    token: registration.token,
  );
}

/// HTTP-only reverse tunnel for agent-status on simple / non-mixed SSH seats.
///
/// Uses [token] from [TeammateBusMcpGateway.registerAgentStatusSession] so the
/// remote agent can authenticate without a TeamBus MCP registration.
RemoteBusMount buildStatusOnlyRemoteBusMount({
  required SshMemberSession memberSession,
  required TeammateBusMcpGatewayPort gateway,
  required Filesystem storageFs,
  required String arch,
  required String token,
}) {
  return RemoteBusMount(
    httpBusPort: gateway.httpPort,
    rawSocketPort: gateway.rawSocketPort,
    memberSession: memberSession,
    storageFs: storageFs,
    arch: arch,
    token: token,
  );
}
