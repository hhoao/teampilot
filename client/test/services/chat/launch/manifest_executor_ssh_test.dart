import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/manifest_executor.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/work_path_projector.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';

import '../../../support/in_memory_filesystem.dart';

const _profile = SshProfile(
  id: 'p1',
  name: 'dev',
  host: 'example.com',
  username: 'alice',
);

void main() {
  test('same-host local flush does not call remote helper', () async {
    var calls = 0;
    final fs = InMemoryFilesystem();
    final manifest = LaunchManifest()..writeFile('/tmp/a.txt', 'A');

    await ManifestExecutor(
      sshClientFactory: _factory(),
      profileById: (_) => _profile,
      remotePlanEndpointFactory: (_) => _RecordingEndpoint(() => calls++),
    ).flush(
      manifest: manifest,
      targetFs: fs,
      sourceFs: fs,
      sshProfileId: _profile.id,
      symlinkProjectionRoot: '/tmp',
      homeRoot: '/tmp',
    );

    expect(calls, 0);
    expect(await fs.readString('/tmp/a.txt'), 'A');
  });

  test(
    'off-home flush sends one canonical plan through remote endpoint',
    () async {
      final source = InMemoryFilesystem();
      final target = InMemoryFilesystem();
      await source.writeString('/home/alice/.claude.json', 'credentials');
      final manifest = LaunchManifest()
        ..copyFile(
          source: '/home/alice/.claude.json',
          destination: '/work/.config/claude.json',
        )
        ..symlink(linkPath: '/work/link', target: '/work/.config');

      late ApplyPlan plan;
      await ManifestExecutor(
        sshClientFactory: _factory(),
        profileById: (_) => _profile,
        remotePlanEndpointFactory: (_) =>
            _RecordingEndpoint(() {}, onPlan: (value) => plan = value),
      ).flush(
        manifest: manifest,
        targetFs: target,
        sourceFs: source,
        sshProfileId: _profile.id,
        symlinkProjectionRoot: '/work',
        homeRoot: '/home/alice',
      );

      expect(plan.workRoot.canonical, '/work');
      expect(plan.operations.whereType<WriteBytes>(), hasLength(1));
      expect(
        plan.operations.whereType<SymlinkPath>().single.target.canonical,
        '/work/.config',
      );
      expect(utf8.decode(plan.blobs.single.bytes), 'credentials');
    },
  );

  test('off-home flush carries small inline writes as plan blobs', () async {
    // A short writeFile stays inline (< applyPlanInlineLimitBytes); the
    // remote plan must still carry its bytes, not re-open them from the
    // (empty) blob store.
    final source = InMemoryFilesystem();
    final target = InMemoryFilesystem();
    late ApplyPlan plan;
    await ManifestExecutor(
      sshClientFactory: _factory(),
      profileById: (_) => _profile,
      remotePlanEndpointFactory: (_) =>
          _RecordingEndpoint(() {}, onPlan: (value) => plan = value),
    ).flush(
      manifest: LaunchManifest()..writeFile('/work/small.txt', 'inline body'),
      targetFs: target,
      sourceFs: source,
      sshProfileId: _profile.id,
      symlinkProjectionRoot: '/work',
      homeRoot: '/work',
    );

    final write = plan.operations.whereType<WriteBytes>().single;
    expect(write.path.canonical, 'small.txt');
    expect(utf8.decode(plan.blobs.single.bytes), 'inline body');
    expect(plan.blobs.single.digest, write.blobDigest);
  });

  test('same-host remote plane uses helper instead of bash or tar', () async {
    var calls = 0;
    final fs = InMemoryFilesystem();
    await fs.writeString('/src/tree/a.txt', 'A');
    final manifest = LaunchManifest()
      ..copyTree(source: '/src/tree', destination: '/work/tree');

    await ManifestExecutor(
      sshClientFactory: _factory(),
      profileById: (_) => _profile,
      remoteBatchOverride: true,
      remotePlanEndpointFactory: (_) => _RecordingEndpoint(() => calls++),
    ).flush(
      manifest: manifest,
      targetFs: fs,
      sourceFs: fs,
      sshProfileId: _profile.id,
      symlinkProjectionRoot: '/work',
      homeRoot: '/work',
    );

    expect(calls, 1);
  });

  test('off-home ssh flush rejects empty work root', () async {
    await expectLater(
      ManifestExecutor(
        sshClientFactory: _factory(),
        profileById: (_) => _profile,
      ).flush(
        manifest: LaunchManifest()..writeFile('/tmp/a.txt', 'x'),
        targetFs: InMemoryFilesystem(),
        sourceFs: InMemoryFilesystem(),
        sshProfileId: _profile.id,
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('work app-data root'),
        ),
      ),
    );
  });

  test('remote recovery result fails the flush', () async {
    final fs = InMemoryFilesystem();
    await expectLater(
      ManifestExecutor(
        sshClientFactory: _factory(),
        profileById: (_) => _profile,
        remotePlanEndpointFactory: (_) =>
            _RecordingEndpoint(() {}, status: ApplyStatus.needsRecovery),
      ).flush(
        manifest: LaunchManifest()..writeFile('/work/a.txt', 'x'),
        targetFs: fs,
        sourceFs: InMemoryFilesystem(),
        sshProfileId: _profile.id,
        symlinkProjectionRoot: '/work',
        homeRoot: '/work',
      ),
      throwsStateError,
    );
  });
}

SshClientFactory _factory() => SshClientFactory(
  credentialStore: InMemorySshCredentialStore(),
  knownHostRepository: InMemorySshKnownHostRepository(),
);

final class _RecordingEndpoint implements RemotePlanEndpoint {
  _RecordingEndpoint(
    this.onExecute, {
    this.onPlan,
    this.status = ApplyStatus.completed,
  });

  final void Function() onExecute;
  final void Function(ApplyPlan)? onPlan;
  final ApplyStatus status;

  @override
  Future<ApplyResult> execute({
    required String payload,
    required String rootIdentity,
  }) async {
    onExecute();
    final plan = PlanCanonicalCodec.decode(
      payload,
      addressing: PathAddressing.posix,
    );
    onPlan?.call(plan);
    return ApplyResult(status: status);
  }
}
