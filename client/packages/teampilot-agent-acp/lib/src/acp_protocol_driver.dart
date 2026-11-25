import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'acp_byte_channel_transport.dart';
import 'acp_protocol_config.dart';
import 'acp_seat_channel.dart';

final class AcpProtocolException implements Exception {
  const AcpProtocolException(this.message);

  final String message;

  @override
  String toString() => 'AcpProtocolException: $message';
}

/// ACP implementation of the contracts [ProtocolDriver].
///
/// It sees only a [ByteChannel] and a [ProtocolSessionContext]; it never
/// reads an agent id, work target, SSH profile, Flutter object, or ChatTab.
final class AcpProtocolDriver implements ProtocolDriver {
  const AcpProtocolDriver(this._config);

  final AcpProtocolConfig _config;

  @override
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  ) async {
    if (context.protocol != AgentProtocol.acp) {
      throw ArgumentError.value(
        context.protocol,
        'context.protocol',
        'expected AgentProtocol.acp',
      );
    }

    final transport = AcpByteChannelTransport(channel);
    final seat = AcpSeatChannel(channel, _config, context);
    final role = acpd.ClientRole()
      ..onRequestPermission((_, request, __) => seat.handlePermission(request))
      ..onSessionUpdate(
        (_, notification) => seat.handleSessionUpdate(notification),
      );
    final connection = role.connect(transport);
    seat.attachConnection(connection);

    try {
      final init = await connection.client.initialize(
        acpd.InitializeRequest(
          protocolVersion: acpd.ProtocolVersion.fromJson(
            _config.protocolVersion,
          ),
          clientCapabilities: const acpd.ClientCapabilities(),
          clientInfo: acpd.Implementation(
            name: _config.clientName,
            version: _config.clientVersion,
          ),
        ),
        timeout: _config.requestTimeout,
      );
      final methodId = _config.authenticateMethodId;
      if (methodId != null && init.authMethods.any((m) => m.id == methodId)) {
        await connection.client.authenticate(
          acpd.AuthenticateRequest(methodId: methodId),
          timeout: _config.requestTimeout,
        );
      }
      final sessionId = await _openSession(connection.client, init, context);
      seat.markReady(sessionId);
      return seat;
    } on acpd.RpcError catch (error, stackTrace) {
      if (_isAuthRequired(error)) {
        seat.emit(
          const AuthRequiredSignal(message: 'ACP authentication required'),
        );
        return seat;
      }
      await seat.close();
      Error.throwWithStackTrace(error, stackTrace);
    } on Object catch (error, stackTrace) {
      await seat.close();
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<String> _openSession(
    acpd.ClientContext client,
    acpd.InitializeResponse init,
    ProtocolSessionContext context,
  ) async {
    final handle = context.nativeSession;
    if (handle == null) {
      final response = await client.newSession(
        acpd.NewSessionRequest(
          cwd: _config.sessionCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: _config.requestTimeout,
      );
      return response.sessionId;
    }

    final capabilities = init.agentCapabilities;
    if (capabilities?.loadSession ?? false) {
      await client.loadSession(
        acpd.LoadSessionRequest(
          sessionId: handle.value,
          cwd: _config.sessionCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: _config.requestTimeout,
      );
      return handle.value;
    }
    if (capabilities?.sessionCapabilities?.resume != null) {
      await client.resumeSession(
        acpd.ResumeSessionRequest(
          sessionId: handle.value,
          cwd: _config.sessionCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: _config.requestTimeout,
      );
      return handle.value;
    }
    throw const AcpProtocolException(
      'agent supports neither session/load nor session/resume',
    );
  }

  static bool _isAuthRequired(Object error) =>
      error is acpd.RpcError && error.code == acpd.ErrorCode.authRequired.code;
}
