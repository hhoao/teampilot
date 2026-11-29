import '../agent_ports.dart';

/// Host-owned identity and credential placement for MCP OAuth clients.
abstract interface class McpOAuthPolicy {
  /// Client identifier used when an authorization server supports CIMD.
  String get clientMetadataUrl;

  /// Directory containing MCP OAuth client registrations and tokens.
  String credentialConfigDir(AgentHomeStorage storage);
}
