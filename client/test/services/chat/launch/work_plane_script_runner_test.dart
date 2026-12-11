import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/work_plane_script_runner.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/services/ssh/worker/ssh_profile_worker_manager.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_storage_types.dart';

import '../../../support/fake_ssh_worker_launcher.dart';

void main() {
  test(
    'SshWorkPlaneScriptRunner sends script on stdin not exec command',
    () async {
      final launcher = FakeSshWorkerLauncher();
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        workerManager: SshProfileWorkerManager(launcher: launcher),
      );

      final runner = SshWorkPlaneScriptRunner(
        sshClientFactory: factory,
        profile: profile,
      );
      await runner.runScript('echo hi', operation: 'test-op');

      expect(launcher.runCommands.single, 'bash -s');
      expect(utf8.decode(launcher.runPayloads.single!), 'echo hi');
      expect(launcher.runCommands.single, isNot(contains('echo hi')));
      expect(factory.hasLiveStorageClient(profile.id), isTrue);
      await factory.close();
    },
  );

  test(
    'SshWorkPlaneScriptRunner.runStdinCommand keeps short exec command',
    () async {
      final launcher = FakeSshWorkerLauncher();
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        workerManager: SshProfileWorkerManager(launcher: launcher),
      );

      final runner = SshWorkPlaneScriptRunner(
        sshClientFactory: factory,
        profile: profile,
      );
      await runner.runStdinCommand(
        command: "mkdir -p '/tmp/root' && gzip -dc | tar -x -C '/tmp/root'",
        stdin: Uint8List.fromList([1, 2, 3]),
        operation: 'Launch overlay extract',
      );
      expect(
        launcher.runCommands.single,
        "mkdir -p '/tmp/root' && gzip -dc | tar -x -C '/tmp/root'",
      );
      expect(launcher.runPayloads.single, [1, 2, 3]);
      await factory.close();
    },
  );

  test('SshWorkPlaneScriptRunner.tryCreate returns null without profile', () {
    expect(
      SshWorkPlaneScriptRunner.tryCreate(
        sshProfileId: null,
        sshClientFactory: null,
        profileById: null,
      ),
      isNull,
    );
  });

  test('SshWorkPlaneScriptRunner throws on non-zero exit', () async {
    final launcher = FakeSshWorkerLauncher(
      runResult: SshWorkerRunResult(
        stdout: Uint8List(0),
        stderr: Uint8List.fromList(utf8.encode('boom')),
        exitCode: 7,
        signalName: null,
      ),
    );
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      workerManager: SshProfileWorkerManager(launcher: launcher),
    );

    final runner = SshWorkPlaneScriptRunner(
      sshClientFactory: factory,
      profile: profile,
    );
    await expectLater(
      runner.runScript('false', operation: 'cursor-home-passthrough'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('cursor-home-passthrough'),
        ),
      ),
    );
    await factory.close();
  });
}
