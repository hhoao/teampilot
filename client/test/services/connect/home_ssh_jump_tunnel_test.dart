import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/connect/home_ssh_jump_tunnel.dart';
import 'package:teampilot/services/ssh/ssh_forward_channel.dart';

class _FakeChannel implements SshForwardByteChannel {
  final _in = StreamController<List<int>>.broadcast();
  final added = <List<int>>[];
  var closed = false;

  @override
  Stream<List<int>> get incoming => _in.stream;

  @override
  void add(List<int> data) => added.add(data);

  @override
  Future<void> close() async {
    closed = true;
    await _in.close();
  }

  void emit(List<int> data) => _in.add(data);
}

Future<void> _pumpUntil(bool Function() ready) async {
  for (var i = 0; i < 200; i++) {
    if (ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition not met in time');
}

void main() {
  test('pipes a loopback socket to the SSH forward in both directions',
      () async {
    final channels = <_FakeChannel>[];
    late (String, int) dialed;
    final tunnel = HomeSshJumpTunnel(
      open: (host, port) async {
        dialed = (host, port);
        final channel = _FakeChannel();
        channels.add(channel);
        return channel;
      },
    );
    await tunnel.start('localhost', 32223);
    expect(tunnel.isClosed, isFalse);

    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      tunnel.port,
    );
    await _pumpUntil(() => channels.isNotEmpty);
    // The home — not this device — resolves the workload address.
    expect(dialed, ('localhost', 32223));
    final channel = channels.single;

    socket.add(utf8.encode('hello'));
    await _pumpUntil(() => channel.added.isNotEmpty);
    expect(utf8.decode(channel.added.first), 'hello');

    final received = <int>[];
    socket.listen(received.addAll);
    channel.emit(utf8.encode('world'));
    await _pumpUntil(() => received.isNotEmpty);
    expect(utf8.decode(received), 'world');

    await tunnel.close();
    expect(tunnel.isClosed, isTrue);
    socket.destroy();
  });
}
