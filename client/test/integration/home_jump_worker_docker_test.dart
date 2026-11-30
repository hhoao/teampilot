@Tags(['integration', 'docker'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/services/connect/home_ssh_jump_tunnel.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/services/ssh/worker/ssh_profile_worker_manager.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_auth_bridge.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_entry.dart';
import 'package:teampilot/services/storage/remote_file_store.dart';

/// Reproduces the phone failure with the *production* worker path:
///
///   workload SFTP -> worker storage -> loopback jump tunnel
///     -> home worker forward -> home sshd -> workload sshd (:32223)
///
/// Topology is served by the `tp-jump` container: home sshd on host:2222
/// (root/rootpass) and a workload sshd on the container's own 127.0.0.1:32223
/// (hhoa/hhpass) that is NOT published to the host, so it is only reachable
/// through the home forward, exactly like the real deployment.
///
/// Run (container up first; skips when :2222 is closed):
///   docker build -t tp-jump -f \
///     client/test/integration/docker/Dockerfile.jump-topology .
///   docker run -d --name tp-jump -p 2222:22 tp-jump
///   cd client && dart run tool/run_tests.dart \
///     test/integration/home_jump_worker_docker_test.dart -t integration
void main() {
  final homePort =
      int.tryParse(Platform.environment['HOME_PORT'] ?? '') ?? 2222;

  // Skips cleanly when the jump-topology container is not running (CI).
  var dockerUp = false;
  setUpAll(() async {
    dockerUp = await _portOpen('127.0.0.1', homePort);
  });
  void requireDocker() {
    if (!dockerUp) {
      markTestSkipped('jump-topology container not running on :$homePort');
    }
  }
  final homeProfile = SshProfile(
    id: 'repro-home',
    name: 'home',
    host: '127.0.0.1',
    port: homePort,
    username: 'root',
  );
  const workloadProfile = SshProfile(
    id: 'repro-workload',
    name: 'rog',
    host: 'localhost',
    port: 32223,
    username: 'hhoa',
  );

  Future<void> runRepro(String label, SshWorkerLauncher launcher) async {
    final credentials = InMemorySshCredentialStore();
    await credentials.savePassword('repro-home', 'rootpass');
    await credentials.savePassword('repro-workload', 'hhpass');

    final knownHosts = InMemorySshKnownHostRepository();
    var jumpPort = 0;

    Future<({InternetAddress address, int port})?> resolve(
      SshProfile profile,
    ) async {
      if (profile.id != workloadProfile.id) return null;
      return (address: InternetAddress.loopbackIPv4, port: jumpPort);
    }

    final bridge = SshWorkerAuthBridge(
      credentialStore: credentials,
      knownHostRepository: knownHosts,
      onHostKeyPrompt: (_) async => true,
      dialTargetResolver: resolve,
    );
    final manager = SshProfileWorkerManager(
      launcher: launcher,
      authChallengeHandlerFor: bridge.handlerFor,
    );
    final factory = SshClientFactory(
      credentialStore: credentials,
      knownHostRepository: knownHosts,
      onHostKeyPrompt: (_) async => true,
      dialTargetResolver: resolve,
      workerAuthBridge: bridge,
      workerManager: manager,
    );

    final tunnel = HomeSshJumpTunnel(
      open: (host, port) => factory.openForwardChannel(homeProfile, host, port),
    );
    await tunnel.start(workloadProfile.host, workloadProfile.port);
    jumpPort = tunnel.port;

    final store = RemoteFileStore(
      profile: workloadProfile,
      clientFactory: factory,
    );

    try {
      final exec = await factory.runOnStorage(
        workloadProfile,
        'cat /home/hhoa/hello.txt',
      );
      expect(
        String.fromCharCodes(exec.stdout).trim(),
        'hello-from-rog',
        reason: '$label: exec over the jump',
      );

      final bytes = await store.readFileBytes('/home/hhoa/hello.txt');
      expect(
        bytes == null ? null : String.fromCharCodes(bytes).trim(),
        'hello-from-rog',
        reason: '$label: SFTP over the jump',
      );

      for (final expected in [32768, 200000, 1048576]) {
        final big = await store.readFileBytes(
          switch (expected) {
            32768 => '/home/hhoa/exact.txt',
            200000 => '/home/hhoa/big.txt',
            _ => '/home/hhoa/mega.txt',
          },
        );
        expect(
          big?.length,
          expected,
          reason: '$label: chunked read of $expected bytes',
        );
      }
    } finally {
      await tunnel.close();
      factory.disconnectAll();
      await factory.close();
    }
  }

  test('direct (in-process) worker: exec + SFTP over the home jump', () async {
    requireDocker();
    if (!dockerUp) return;
    await runRepro('direct', DirectSshWorkerLauncher());
  });

  test('isolate worker (production default): exec + SFTP over the home jump',
      () async {
    requireDocker();
    if (!dockerUp) return;
    await runRepro('isolate', const IsolateSshWorkerLauncher());
  });

  // Sweeps every SFTP operation the app-data materialize performs, so the one
  // that fails over the jump is named instead of surfacing as a bare
  // `sftp_error`.
  test('materialize op sweep over the home jump', () async {
    requireDocker();
    if (!dockerUp) return;
    final credentials = InMemorySshCredentialStore();
    await credentials.savePassword('repro-home', 'rootpass');
    await credentials.savePassword('repro-workload', 'hhpass');
    final knownHosts = InMemorySshKnownHostRepository();
    var jumpPort = 0;

    Future<({InternetAddress address, int port})?> resolve(
      SshProfile profile,
    ) async {
      if (profile.id != workloadProfile.id) return null;
      return (address: InternetAddress.loopbackIPv4, port: jumpPort);
    }

    final bridge = SshWorkerAuthBridge(
      credentialStore: credentials,
      knownHostRepository: knownHosts,
      onHostKeyPrompt: (_) async => true,
      dialTargetResolver: resolve,
    );
    final factory = SshClientFactory(
      credentialStore: credentials,
      knownHostRepository: knownHosts,
      onHostKeyPrompt: (_) async => true,
      dialTargetResolver: resolve,
      workerAuthBridge: bridge,
      workerManager: SshProfileWorkerManager(
        launcher: const IsolateSshWorkerLauncher(),
        authChallengeHandlerFor: bridge.handlerFor,
      ),
    );
    final tunnel = HomeSshJumpTunnel(
      open: (host, port) => factory.openForwardChannel(homeProfile, host, port),
    );
    await tunnel.start(workloadProfile.host, workloadProfile.port);
    jumpPort = tunnel.port;
    final store = RemoteFileStore(
      profile: workloadProfile,
      clientFactory: factory,
    );

    const root = '/home/hhoa/tp-op-sweep';
    final failures = <String>[];
    Future<void> step(String name, Future<void> Function() body) async {
      try {
        await body();
      } on Object catch (error) {
        failures.add('$name => $error');
      }
    }

    try {
      await step('ensureDirectory', () => store.ensureDirectory('$root/a/b'));
      await step(
        'writeBytes',
        () => store.writeBytes('$root/a/b/file.txt', Uint8List(4096)),
      );
      await step('readFileBytes', () async {
        final bytes = await store.readFileBytes('$root/a/b/file.txt');
        expect(bytes?.length, 4096);
      });
      await step('writeFile', () => store.writeFile('$root/a/b/s.txt', 'hi'));
      await step(
        'appendBytes',
        () => store.appendBytes('$root/a/b/s.txt', Uint8List.fromList([33])),
      );
      await step('stat', () async => store.stat('$root/a/b/file.txt'));
      await step('listDirectoryEntries', () async {
        await store.listDirectoryEntries('$root/a/b');
      });
      await step('createSymlink', () async {
        await store.createSymlink(
          target: '$root/a/b/file.txt',
          linkPath: '$root/link',
        );
      });
      await step('readlink', () async => store.readlink('$root/link'));
      await step('realpath', () async => store.realpath('$root/link'));
      await step('readFileBytesRange head (early cancel)', () async {
        final head = await store.readFileBytesRange(
          '$root/a/b/file.txt',
          offset: 0,
          length: 100,
        );
        expect(head?.length, 100);
      });
      await step('readFileBytesRange mid', () async {
        final mid = await store.readFileBytesRange(
          '/home/hhoa/mega.txt',
          offset: 400000,
          length: 1024,
        );
        expect(mid?.length, 1024);
      });
      await step('readFileBytesRange tail', () async {
        final tail = await store.readFileBytesRange(
          '/home/hhoa/mega.txt',
          offset: 1048576 - 128,
          length: 128,
        );
        expect(tail?.length, 128);
      });
      await step('removeRecursive', () => store.removeRecursive(root));
    } finally {
      await tunnel.close();
      factory.disconnectAll();
      await factory.close();
    }

    expect(failures, isEmpty, reason: 'failing ops: $failures');
  });
}

Future<bool> _portOpen(String host, int port) async {
  try {
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 1),
    );
    socket.destroy();
    return true;
  } on Object {
    return false;
  }
}
