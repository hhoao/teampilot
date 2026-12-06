import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'acp_byte_channel_transport.dart';
import 'acp_protocol_config.dart';
import 'acp_protocol_version.dart';
import 'acp_seat_channel.dart';

final class AcpProtocolException implements Exception {
  const AcpProtocolException(this.message, {this.flagRejected = false});

  const AcpProtocolException.flagRejected(this.message) : flagRejected = true;

  final String message;
  final bool flagRejected;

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
      ..handleRequest(
        'session/request_permission',
        (params, _) => seat.handlePermission(params),
      )
      ..handleNotification(
        '_auth/status_update',
        (params, _) => seat.handleAuthNotification(params),
      )
      ..handleNotification('session/update', (params, _) {
        final raw = Map<String, Object?>.from(params);
        final frame = raw['update'];
        if (frame is Map) {
          final route = _config.routeSessionUpdate?.call(
            Map<String, Object?>.from(frame),
          );
          if (route != null) {
            if (route.drop) return;
            final private = route.privateFrame;
            if (private != null) {
              seat.handlePrivateSessionUpdate(raw, private);
              return;
            }
          }
        }
        try {
          seat.handleSessionUpdate(
            acpd.SessionUpdateNotification.fromJson(params),
          );
        } on FormatException {
          seat.handleRawSessionUpdate(params);
        }
      });
    for (final method in _config.blockingClientMethods) {
      role.handleRequest(
        method,
        (params, _) => seat.handleClientRequest(method, params),
      );
    }
    for (final method in _config.notificationClientMethods) {
      role.handleNotification(
        method,
        (params, _) => seat.handleClientNotification(method, params),
      );
      role.handleRequest(
        method,
        (params, _) => seat.handleClientNotificationRequest(method, params),
      );
    }
    final connection = role.connect(transport);
    seat.attachConnection(connection);

    try {
      final initializeJson = acpd.InitializeRequest(
        protocolVersion: acpd.ProtocolVersion.fromJson(_config.protocolVersion),
        clientCapabilities: acpd.ClientCapabilities(
          fs: const acpd.FileSystemCapabilities(
            readTextFile: false,
            writeTextFile: false,
          ),
          terminal: false,
          session: const acpd.ClientSessionCapabilities(
            compaction: acpd.CompactionCapabilities(),
          ),
          meta: _config.clientCapabilitiesMeta,
        ),
        clientInfo: acpd.Implementation(
          name: _config.clientName,
          version: _config.clientVersion,
        ),
      ).toJson();
      final extensions = _config.clientCapabilitiesExtensions;
      if (extensions.isNotEmpty) {
        final capabilities =
            initializeJson['clientCapabilities'] as Map<String, Object?>;
        capabilities.addAll(extensions);
      }
      final init = await _raceProcessExit(
        connection.connection.sendRequest(
          acpd.InitializeRequest.methodName,
          params: initializeJson,
          mapResult: (result) {
            final json = acpd.asJsonObject(result);
            final version = json['protocolVersion'];
            // The agent must answer with the version we asked for; anything
            // else is a protocol this client cannot speak.
            if (version != _config.protocolVersion) {
              throw AcpUnsupportedProtocolVersion(version);
            }
            return acpd.InitializeResponse.fromJson(json);
          },
          timeout: _config.requestTimeout,
        ),
        channel,
      );
      final methodId = _config.authenticateMethodId;
      if (methodId != null && init.authMethods.any((m) => m.id == methodId)) {
        await _raceProcessExit(
          connection.client.authenticate(
            acpd.AuthenticateRequest(methodId: methodId),
            timeout: _config.requestTimeout,
          ),
          channel,
        );
      }
      seat.setLoadHistorySupported(
        init.agentCapabilities?.loadSession ?? false,
      );
      final handle = context.nativeSession;
      if (handle != null) {
        seat.prepareSession(
          handle.value,
          suppressBootstrapUpdates: _config.suppressBootstrapUpdates,
        );
      }
      final opened = await _openSession(connection.client, init, context);
      seat.markReady(
        opened.sessionId,
        configOptions: opened.configOptions,
        modes: opened.modes,
      );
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

  Future<_OpenedSession> _openSession(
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
      return _OpenedSession(
        response.sessionId,
        response.configOptions,
        response.modes,
      );
    }

    final capabilities = init.agentCapabilities;
    final resumeCwd = capabilities?.sessionCapabilities?.list != null
        ? await _discoverSessionCwd(client, handle.value) ?? _config.sessionCwd
        : _config.sessionCwd;
    if (capabilities?.loadSession ?? false) {
      final response = await client.loadSession(
        acpd.LoadSessionRequest(
          sessionId: handle.value,
          cwd: resumeCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: _config.requestTimeout,
      );
      return _OpenedSession(
        handle.value,
        response.configOptions,
        response.modes,
      );
    }
    if (capabilities?.sessionCapabilities?.resume != null) {
      final response = await client.resumeSession(
        acpd.ResumeSessionRequest(
          sessionId: handle.value,
          cwd: resumeCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: _config.requestTimeout,
      );
      return _OpenedSession(
        handle.value,
        response.configOptions,
        response.modes,
      );
    }
    throw const AcpProtocolException(
      'agent supports neither session/load nor session/resume',
    );
  }

  Future<String?> _discoverSessionCwd(
    acpd.ClientContext client,
    String sessionId,
  ) async {
    try {
      String? cursor;
      for (var page = 0; page < 20; page++) {
        final response = await client.listSessions(
          acpd.ListSessionsRequest(cursor: cursor),
          timeout: _config.requestTimeout,
        );
        for (final session in response.sessions) {
          if (session.sessionId == sessionId) {
            final cwd = session.cwd.trim();
            return cwd.isEmpty ? null : cwd;
          }
        }
        cursor = response.nextCursor;
        if (cursor == null || cursor.isEmpty) return null;
      }
    } on Object {
      // The launch cwd remains a valid fallback; load/resume surfaces errors.
    }
    return null;
  }

  Future<T> _raceProcessExit<T>(
    Future<T> handshake,
    ByteChannel channel,
  ) async {
    handshake.ignore();
    final exit = channel.exitCode.then<int>((code) => code);
    final result = await Future.any<T>([
      handshake,
      exit.then<T>((code) {
        if (code == 0) {
          throw const AcpProtocolException(
            'Agent process exited cleanly before completing the ACP handshake',
          );
        }
        throw AcpProtocolException.flagRejected(
          'Agent process exited with code $code before completing the ACP handshake',
        );
      }),
    ]);
    // Do not leave the losing exit future attached to the channel.
    exit.ignore();
    return result;
  }

  static bool _isAuthRequired(Object error) =>
      error is acpd.RpcError && error.code == acpd.ErrorCode.authRequired.code;
}

final class _OpenedSession {
  const _OpenedSession(this.sessionId, this.configOptions, this.modes);

  final String sessionId;
  final List<acpd.SessionConfigOption> configOptions;
  final acpd.SessionModeState? modes;
}
