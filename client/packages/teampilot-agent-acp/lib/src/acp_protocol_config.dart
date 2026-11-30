import 'package:acpd/acpd.dart' as acpd;
import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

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
    this.suppressBootstrapUpdates = true,
    this.supportsInPlaceSessionLoad = true,
    this.permissionTimeout = const Duration(hours: 24),
    this.cancelStopGrace = const Duration(milliseconds: 1500),
    this.clientCapabilitiesMeta = const {},
    this.blockingClientMethods = const [],
    this.notificationClientMethods = const [],
    this.translateStopMeta,
    this.translateStopError,
    this.isAuthRequiredStop,
    this.translateOutOfTurnRunEnd,
    this.translatePrivateSessionUpdate,
    this.encodeClientRequestCancelled,
    this.decodeClientRequest,
    this.encodeClientRequestResponse,
    this.encodeClientNotificationAck,
    this.decodeClientNotification,
    this.encodePermissionResponse,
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

  /// Whether load/resume replay is hidden until the first prompt or explicit
  /// history load. Session metadata is never suppressed.
  final bool suppressBootstrapUpdates;
  final bool supportsInPlaceSessionLoad;

  /// Maximum time a surfaced permission remains held before cancellation.
  final Duration permissionTimeout;

  final Duration cancelStopGrace;
  final Map<String, Object?> clientCapabilitiesMeta;
  final List<String> blockingClientMethods;
  final List<String> notificationClientMethods;
  final String? Function(String stopReason, Map<String, Object?> meta)?
  translateStopMeta;
  final String? Function(Object error, {required bool suppressAbort})?
  translateStopError;
  final bool Function(String message)? isAuthRequiredStop;
  final String? Function(Map<String, Object?> update)? translateOutOfTurnRunEnd;
  final Map<String, Object?>? Function(Map<String, Object?> update)?
  translatePrivateSessionUpdate;
  final Map<String, Object?> Function()? encodeClientRequestCancelled;
  final SeatInteraction? Function(String method, Map<String, Object?> params)?
  decodeClientRequest;
  final Map<String, Object?> Function(
    String method,
    SeatInteraction interaction,
    SeatInteractionResponse response,
  )?
  encodeClientRequestResponse;
  final Map<String, Object?> Function(
    String method,
    Map<String, Object?> params,
  )?
  encodeClientNotificationAck;
  final List<SeatContentEvent> Function(
    String method,
    Map<String, Object?> params,
  )?
  decodeClientNotification;

  /// Wire JSON for a `session/request_permission` reply.
  ///
  /// Defaults to the ACP-nested form; agents that read a different shape
  /// override it through their capability translator.
  final Map<String, Object?> Function(acpd.RequestPermissionOutcome outcome)?
  encodePermissionResponse;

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
    suppressBootstrapUpdates,
    supportsInPlaceSessionLoad,
    permissionTimeout,
    cancelStopGrace,
    clientCapabilitiesMeta,
    blockingClientMethods,
    notificationClientMethods,
    translateStopMeta,
    translateStopError,
    isAuthRequiredStop,
    translateOutOfTurnRunEnd,
    translatePrivateSessionUpdate,
    encodeClientRequestCancelled,
    decodeClientRequest,
    encodeClientRequestResponse,
    encodeClientNotificationAck,
    decodeClientNotification,
    encodePermissionResponse,
  ];
}
