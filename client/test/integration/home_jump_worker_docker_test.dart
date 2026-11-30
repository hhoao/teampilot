@Tags(['integration', 'docker'])
library;

import 'dart:io';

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
/// Run (container up first):
///   docker run -d --name tp-jump -p 2222:22 tp-jump
///   cd client && dart run tool/run_tests.dart \
///     test/integration/home_jump_worker_docker_test.dart -t integration
void main() {
  final homePort =
      int.tryParse(Platform.environment['HOME_PORT'] ?? '') ?? 2222;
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
    await runRepro('direct', DirectSshWorkerLauncher());
  });

  test('isolate worker (production default): exec + SFTP over the home jump',
      () async {
    await runRepro('isolate', const IsolateSshWorkerLauncher());
  });
}
