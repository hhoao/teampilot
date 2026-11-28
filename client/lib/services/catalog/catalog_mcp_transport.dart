import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../chat/team_bus/mcp/bus_bridge_locator.dart';
import 'catalog_mcp_constants.dart';

/// Catalog MCP transport for one seat (parallel to [resolveMemberBusMcpTransportConfig]).
///
/// Remote always uses the idle HTTP tunnel + [catalogMcpPath] (never relay argv).
/// Local stdio reuses `teammate_bus_bridge` with `--bus-url` set to the full
/// catalog URL — no extra flag.
///
/// [isLocalNative] reports whether the home plane is a native local backend
/// (the host loopback bridge exe is only reachable from a local native PTY).
Map<String, Object?> resolveCatalogMcpTransportConfig({
  required AgentCapabilityCatalog cliRegistry,
  required Uri catalogEndpoint,
  required String sessionId,
  required String memberId,
  required AgentId cli,
  required bool isLocalNative,
  RemoteBusBinding? remoteBinding,
  String? Function()? bridgeLocator,
  String? teamGenerationToken,
}) {
  if (remoteBinding != null) {
    return {
      'type': 'http',
      'url':
          'http://127.0.0.1:${remoteBinding.idleHttpTunnelPort}$catalogMcpPath',
      'headers': <String, String>{
        teammateBusMcpMemberHeader: memberId,
        teammateBusMcpSessionHeader: sessionId,
        teammateBusTokenHeader: remoteBinding.token,
        if (teamGenerationToken != null && teamGenerationToken.isNotEmpty)
          'X-Team-Generation-Token': teamGenerationToken,
      },
    };
  }

  String? localBridge;
  final supportsBridge =
      cliRegistry
          .capability<TeamBehaviorCapability>(cli)
          ?.supportsLocalStdioBridge ??
      false;
  if (supportsBridge && isLocalNative) {
    localBridge = (bridgeLocator ?? BusBridgeLocator.resolve)();
  }
  if (localBridge != null) {
    return teammateBusMcpServerConfigStdio(
      bridgePath: localBridge,
      endpoint: catalogEndpoint,
      memberId: memberId,
      sessionId: sessionId,
    );
  }
  return teammateBusMcpServerConfig(
    endpoint: catalogEndpoint,
    memberId: memberId,
    sessionId: sessionId,
  );
}

Map<String, Map<String, Object?>> withCatalogMcpServer({
  required Map<String, Map<String, Object?>> extra,
  required Map<String, Object?> catalogConfig,
}) {
  return {...extra, catalogMcpServerName: catalogConfig};
}

/// Injects `teampilot` into [extra] unless this is a remote seat with no tunnel.
///
/// Host-local stdio / `127.0.0.1` catalog URLs are reachable only from native
/// local PTY. SSH (and Termux) seats without a [RemoteBusBinding] omit the
/// server so the remote agent is not pointed at unreachable host loopback.
Map<String, Map<String, Object?>> extraMcpServersWithCatalog({
  required Map<String, Map<String, Object?>> extra,
  required bool isRemoteSeat,
  required RemoteBusBinding? remoteBinding,
  required Map<String, Object?> Function() catalogConfig,
}) {
  if (isRemoteSeat && remoteBinding == null) {
    return extra;
  }
  return withCatalogMcpServer(extra: extra, catalogConfig: catalogConfig());
}
