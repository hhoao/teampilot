@Tags(['integration'])
library;

import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/connect/home_ssh_jump_tunnel.dart';
import 'package:teampilot/services/ssh/ssh_forward_channel.dart';

/// Adapter over dartssh2's forward channel that does NOT disconnect the shared
/// home client on close (the jump keeps the home connection for new forwards).
class _Fwd implements SshForwardByteChannel {
  _Fwd(this._ch);
  final SSHForwardChannel _ch;
  @override
  Stream<List<int>> get incoming => _ch.stream;
  @override
  void add(List<int> data) => _ch.sink.add(data);
  @override
  Future<void> close() => _ch.close();
}

Future<bool> _open(String host, int port) async {
  try {
    final s = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 1),
    );
    s.destroy();
    return true;
  } on Object {
    return false;
  }
}

void main() {
  test('SFTP through home forwardLocal jump (Docker repro)', () async {
    // Requires the tp-jump container: home sshd on 127.0.0.1:2222 (root),
    // internal rog sshd on localhost:32223 (user hhoa).
    if (!await _open('127.0.0.1', 2222)) {
      markTestSkipped('jump-topology container not running on :2222');
      return;
    }

    final home = SSHClient(
      await SSHSocket.connect('127.0.0.1', 2222),
      username: 'root',
      onPasswordRequest: () => 'rootpass',
    );
    await home.authenticated;

    final tunnel = HomeSshJumpTunnel(
      open: (host, port) async => _Fwd(await home.forwardLocal(host, port)),
    );
    await tunnel.start('localhost', 32223);
    // ignore: avoid_print
    print('[repro] jump loopback = 127.0.0.1:${tunnel.port}');

    final work = SSHClient(
      await SSHSocket.connect('127.0.0.1', tunnel.port),
      username: 'hhoa',
      onPasswordRequest: () => 'hhpass',
    );
    await work.authenticated.timeout(const Duration(seconds: 20));
    // ignore: avoid_print
    print('[repro] workload AUTH OK');

    final execOut = await work.run('echo exec-ok; cat /home/hhoa/hello.txt');
    // ignore: avoid_print
    print('[repro] exec = ${String.fromCharCodes(execOut)}');

    final sftp = await work.sftp();
    final file = await sftp.open('/home/hhoa/hello.txt');
    final bytes = await file.readBytes().timeout(const Duration(seconds: 20));
    // ignore: avoid_print
    print('[repro] sftp read = ${String.fromCharCodes(bytes)}');
    expect(String.fromCharCodes(bytes).trim(), 'hello-from-rog');

    await work.close();
    await tunnel.close();
    await home.close();
  }, timeout: const Timeout(Duration(seconds: 60)));
}
