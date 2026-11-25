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
    this.promptTimeout,
  });

  final String clientName;
  final String clientVersion;
  final int protocolVersion;
  final String sessionCwd;
  final List<String> additionalDirectories;
  final List<acpd.McpServer> mcpServers;
  final Map<String, Object?> sessionMeta;
  final String? authenticateMethodId;

  /// Deadline for handshake and session requests only.
  final Duration requestTimeout;

  /// Deadline for `session/prompt` only. Null means no prompt deadline; a
  /// long-running turn must not inherit the short handshake timeout.
  final Duration? promptTimeout;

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
    promptTimeout,
  ];
}
