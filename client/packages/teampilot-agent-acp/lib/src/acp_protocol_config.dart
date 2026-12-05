import 'package:acpd/acpd.dart' as acpd;
import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

/// Pre-decode routing for one raw `session/update` inner payload.
///
/// [drop] discards agent-private child-agent traffic; [privateFrame] replaces
/// the frame with an agent-private one the runtime decodes itself.
typedef AcpSessionUpdateRoute = ({
  bool drop,
  Map<String, Object?>? privateFrame,
});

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
    this.clientCapabilitiesExtensions = const {},
    this.blockingClientMethods = const [],
    this.notificationClientMethods = const [],
    this.translateStopMeta,
    this.translateStopError,
    this.isAuthRequiredStop,
    this.translateOutOfTurnRunEnd,
    this.decodeHistoryReplayMarker,
    this.translatePrivateSessionUpdate,
    this.routeSessionUpdate,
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

  /// Extra `_meta` under `clientCapabilities`.
  final Map<String, Object?> clientCapabilitiesMeta;

  /// Extra top-level fields of `clientCapabilities`.
  ///
  /// The subagents RFD places `subagents` beside `fs`/`terminal`, not under
  /// `_meta`; adapters that implement it (`claude-agent-acp`, `codex-acp`)
  /// read it there.
  final Map<String, Object?> clientCapabilitiesExtensions;
  final List<String> blockingClientMethods;
  final List<String> notificationClientMethods;
  final String? Function(String stopReason, Map<String, Object?> meta)?
  translateStopMeta;
  final String? Function(Object error, {required bool suppressAbort})?
  translateStopError;
  final bool Function(String message)? isAuthRequiredStop;
  final String? Function(Map<String, Object?> update)? translateOutOfTurnRunEnd;

  /// Reads an agent's private history-replay start/end marker from a
  /// `session/update` `_meta`; null when the update is not a marker.
  ///
  /// When a replay carries markers, the seat suppresses only the marked window
  /// instead of every frame until the first prompt.
  final bool? Function(Map<String, Object?> updateMeta)?
  decodeHistoryReplayMarker;
  final Map<String, Object?>? Function(Map<String, Object?> update)?
  translatePrivateSessionUpdate;

  /// Classifies a raw `session/update` inner payload before ACP decoding.
  ///
  /// Runs on the original wire map, so the agent can inspect `_meta` keys that
  /// the schema types would otherwise drop. Null keeps standard decoding.
  final AcpSessionUpdateRoute Function(Map<String, Object?> update)?
  routeSessionUpdate;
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
    clientCapabilitiesExtensions,
    blockingClientMethods,
    notificationClientMethods,
    translateStopMeta,
    translateStopError,
    isAuthRequiredStop,
    translateOutOfTurnRunEnd,
    decodeHistoryReplayMarker,
    translatePrivateSessionUpdate,
    routeSessionUpdate,
    encodeClientRequestCancelled,
    decodeClientRequest,
    encodeClientRequestResponse,
    encodeClientNotificationAck,
    decodeClientNotification,
    encodePermissionResponse,
  ];
}
