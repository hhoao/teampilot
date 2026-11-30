import 'dart:async';
import 'dart:io';

import '../../utils/logging/logger_utils.dart';
import '../ssh/ssh_forward_channel.dart';

/// Phone-side local forward that reaches a target **through the home's SSH
/// connection**.
///
/// The home sshd dials `host:port` from its own network, so a `localhost:…`
/// host means the *home's* localhost, not this device's. Each accepted loopback
/// connection on this device is piped to its own forwarded byte channel, so
/// concurrent sessions never interleave bytes and the loopback port stays
/// stable for the workload profile's pooled clients.
///
/// Used when the home is a direct-SSH connection (no relay pairing), which the
/// relay-target path cannot serve.
class HomeSshJumpTunnel {
  HomeSshJumpTunnel({
    required Future<SshForwardByteChannel> Function(String host, int port) open,
  }) : _open = open;

  final Future<SshForwardByteChannel> Function(String host, int port) _open;

  ServerSocket? _server;
  final Set<Socket> _sockets = {};
  final Set<SshForwardByteChannel> _channels = {};

  InternetAddress get address => InternetAddress.loopbackIPv4;

  int get port => _server?.port ?? 0;

  bool get isClosed => _server == null;

  Future<void> start(String host, int port) async {
    if (_server != null) throw StateError('jump tunnel already started');
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(
      (client) => unawaited(_bridge(client, host, port)),
      onError: (Object _) {},
      cancelOnError: false,
    );
  }

  Future<void> _bridge(Socket client, String host, int port) async {
    final SshForwardByteChannel channel;
    try {
      channel = await _open(host, port);
      AppLogger.instance.i('[home-jump] bridge open ok $host:$port');
    } on Object catch (error) {
      AppLogger.instance.w('[home-jump] bridge forward FAILED $host:$port: $error');
      client.destroy();
      return;
    }
    _sockets.add(client);
    _channels.add(channel);
    client.listen(
      channel.add,
      onDone: () => unawaited(channel.close()),
      onError: (Object e) {
        AppLogger.instance.w('[home-jump] bridge client->fw error: $e');
        unawaited(channel.close());
      },
      cancelOnError: true,
    );
    channel.incoming.listen(
      client.add,
      onDone: () {
        AppLogger.instance.w('[home-jump] bridge fw->client DONE (fw ended) $host:$port');
        _drop(client, channel);
      },
      onError: (Object e) {
        AppLogger.instance.w('[home-jump] bridge fw->client error: $e');
        _drop(client, channel);
      },
      cancelOnError: true,
    );
  }

  void _drop(Socket client, SshForwardByteChannel channel) {
    client.destroy();
    _sockets.remove(client);
    _channels.remove(channel);
  }

  Future<void> close() async {
    final server = _server;
    _server = null;
    await server?.close();
    final sockets = List.of(_sockets);
    _sockets.clear();
    for (final socket in sockets) {
      socket.destroy();
    }
    final channels = List.of(_channels);
    _channels.clear();
    for (final channel in channels) {
      await channel.close();
    }
  }
}
