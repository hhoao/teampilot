import 'package:acpd/acpd.dart' as acpd;
import 'package:equatable/equatable.dart';

/// Protocol-only ACP configuration consumed by `AcpProtocolDriver`.
///
/// [sessionCwd] is the directory sent as `session/new.cwd` (and to
/// `session/load` / `session/resume`); it is a protocol parameter, not a
/// work-target or SSH fact. No agent id, transport, or UI data lives here.
final class AcpProtocolConfig extends Equatable {
  const AcpProtocolConfig({
    this.clientName = 'teampilot',
    this.clientVersion = '0.1.0',
    this.protocolVersion = 1,
    this.sessionCwd = '.',
    this.additionalDirectories = const [],
    this.mcpServers = const [],
    this.sessionMeta = const {},
    this.authenticateMethodId,
    this.requestTimeout = const Duration(seconds: 30),
  });

  final String clientName;
  final String clientVersion;
  final int protocolVersion;
  final String sessionCwd;
  final List<String> additionalDirectories;
  final List<acpd.McpServer> mcpServers;
  final Map<String, Object?> sessionMeta;
  final String? authenticateMethodId;
  final Duration requestTimeout;

  @override
  List<Object?> get props => [
    clientName,
    clientVersion,
    protocolVersion,
    sessionCwd,
    additionalDirectories,
    mcpServers,
    sessionMeta,
    authenticateMethodId,
    requestTimeout,
  ];
}
