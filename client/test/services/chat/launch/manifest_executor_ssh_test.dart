import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/apply_plan.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/manifest_executor.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/work_path_projector.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/work_plane_applier.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/utils/logging/logger.dart';

import '../../../support/in_memory_filesystem.dart';

class _RecordedExec {
  const _RecordedExec({required this.command, this.stdin});

  final String command;
  final List<int>? stdin;
}

void main() {
  test('ssh manifest flush keeps storage pool alive', () async {
    var createCount = 0;
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        createCount += 1;
        return _RunnableClient();
      },
    );

    await factory.clientForStorage(profile);
    expect(factory.hasLiveStorageClient(profile.id), isTrue);
    expect(createCount, 1);

    final fs = InMemoryFilesystem();
    final manifest = LaunchManifest()
      ..writeFile('/tmp/cursor/settings.json', '{}');
    final executor = ManifestExecutor(
      sshClientFactory: factory,
      profileById: (_) => profile,
    );

    await executor.flush(
      manifest: manifest,
      targetFs: fs,
      sourceFs: fs,
      sshProfileId: profile.id,
      symlinkProjectionRoot: '/tmp',
      homeRoot: '/tmp',
    );

    expect(createCount, 1);
    expect(factory.hasLiveStorageClient(profile.id), isTrue);
  });

  test('same-host ssh flush applies in process without ssh execs', () async {
    final execs = <_RecordedExec>[];
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _RunnableClient(
          onRun: (command, stdin) {
            execs.add(_RecordedExec(command: command, stdin: stdin));
          },
        );
      },
    );

    final fs = InMemoryFilesystem();
    await fs.writeString('/src/tree/a.txt', 'A');
    final manifest = LaunchManifest()
      ..copyTree(source: '/src/tree', destination: '/dst/tree')
      ..symlink(linkPath: '/dst/home/.npm', target: '/dst/.npm');

    await ManifestExecutor(
      sshClientFactory: factory,
      profileById: (_) => profile,
    ).flush(
      manifest: manifest,
      targetFs: fs,
      sourceFs: fs,
      sshProfileId: profile.id,
      symlinkProjectionRoot: '/dst',
      homeRoot: '/dst',
    );

    expect(execs, isEmpty);
    expect(await fs.readString('/dst/tree/a.txt'), 'A');
    expect(await fs.readSymlinkTarget('/dst/home/.npm'), '/dst/.npm');
  });

  test('same-host remote-plane flush batches through ssh exec', () async {
    final execs = <_RecordedExec>[];
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _RunnableClient(
          onRun: (command, stdin) {
            execs.add(_RecordedExec(command: command, stdin: stdin));
          },
        );
      },
    );

    final fs = InMemoryFilesystem();
    await fs.writeString('/src/tree/a.txt', 'A');
    final manifest = LaunchManifest()
      ..copyTree(source: '/src/tree', destination: '/dst/tree');

    await ManifestExecutor(
      sshClientFactory: factory,
      profileById: (_) => profile,
      remoteBatchOverride: true,
    ).flush(
      manifest: manifest,
      targetFs: fs,
      sourceFs: fs,
      sshProfileId: profile.id,
      symlinkProjectionRoot: '/dst',
      homeRoot: '/dst',
    );

    expect(execs, isNotEmpty, reason: 'SFTP planes must not apply per-file');
    expect(
      execs.any(
        (e) => e.command.contains('bash -s') || e.command.contains('tar'),
      ),
      isTrue,
    );
  });

  test('same-host remote copy flushes without shipping file bytes', () async {
    final execs = <_RecordedExec>[];
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _RunnableClient(
          onRun: (command, stdin) {
            execs.add(_RecordedExec(command: command, stdin: stdin));
          },
        );
      },
    );

    final fs = InMemoryFilesystem();
    await fs.writeString('/dst/cache/tree/a.txt', 'A');
    final manifest = LaunchManifest()
      ..copyTree(source: '/dst/cache/tree', destination: '/dst/session/tree');

    await ManifestExecutor(
      sshClientFactory: factory,
      profileById: (_) => profile,
      remoteBatchOverride: true,
      serverSideCopyOverride: true,
    ).flush(
      manifest: manifest,
      targetFs: fs,
      sourceFs: fs,
      sshProfileId: profile.id,
      symlinkProjectionRoot: '/dst',
      homeRoot: '/dst',
    );

    expect(execs, hasLength(1), reason: 'one script, no tar extract epoch');
    expect(execs.single.command, 'bash -s');
    expect(utf8.decode(execs.single.stdin!), contains('cp -R'));
    expect(execs.single.stdin!.length < 4096, isTrue);
  });

  test('off-home ssh flush rejects empty work root', () async {
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _RunnableClient();
      },
    );
    await expectLater(
      ManifestExecutor(
        sshClientFactory: factory,
        profileById: (_) => profile,
      ).flush(
        manifest: LaunchManifest()..writeFile('/tmp/a.txt', 'x'),
        targetFs: InMemoryFilesystem(),
        sourceFs: InMemoryFilesystem(),
        sshProfileId: profile.id,
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('work app-data root'),
        ),
      ),
    );
  });

  test(
    'off-home provided copyTree flushes one ln script without tar exec',
    () async {
      final execs = <_RecordedExec>[];
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _RunnableClient(
            onRun: (command, stdin) {
              execs.add(_RecordedExec(command: command, stdin: stdin));
            },
          );
        },
      );
      final sourceFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      await sourceFs.writeString('/h/plugins/installed/foo/a.txt', 'A');
      await workFs.ensureDir('/w/plugins/installed/foo');
      final manifest = LaunchManifest()
        ..copyTree(
          source: '/h/plugins/installed/foo',
          destination: '/w/sessions/pool/foo',
        );

      await ManifestExecutor(
        sshClientFactory: factory,
        profileById: (_) => profile,
      ).flush(
        manifest: manifest,
        targetFs: workFs,
        sourceFs: sourceFs,
        sshProfileId: profile.id,
        symlinkProjectionRoot: '/w',
        homeRoot: '/h',
      );

      expect(execs, hasLength(1));
      expect(execs.single.command, 'bash -s');
      expect(
        utf8.decode(execs.single.stdin!),
        contains("ln -sfn -- '/w/plugins/installed/foo'"),
      );
    },
  );

  test(
    'off-home copyTree outside shared bundles counts each tree blob',
    () async {
      final execs = <_RecordedExec>[];
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _RunnableClient(
            onRun: (command, stdin) {
              execs.add(_RecordedExec(command: command, stdin: stdin));
            },
          );
        },
      );
      final sourceFs = InMemoryFilesystem();
      final workFs = InMemoryFilesystem();
      const fileA = 'alpha';
      const fileB = 'beta';
      await sourceFs.writeString(
        '/h/workspace/workspaces/w1/config/claude/agents/a.txt',
        fileA,
      );
      await sourceFs.writeString(
        '/h/workspace/workspaces/w1/config/claude/agents/b.txt',
        fileB,
      );
      final manifest = LaunchManifest()
        ..copyTree(
          source: '/h/workspace/workspaces/w1/config/claude/agents',
          destination: '/w/sessions/pool/agents',
        );

      final before = await appLogger.getPendingLogLines();
      await ManifestExecutor(
        sshClientFactory: factory,
        profileById: (_) => profile,
      ).flush(
        manifest: manifest,
        targetFs: workFs,
        sourceFs: sourceFs,
        sshProfileId: profile.id,
        symlinkProjectionRoot: '/w',
        homeRoot: '/h',
      );
      final lines = (await appLogger.getPendingLogLines()).skip(before.length);

      final applyPlanLine = lines.firstWhere(
        (l) => l.contains('[session-launch] apply-plan protocol='),
      );
      final blobCount = RegExp(
        r'blobs=(\d+)',
      ).firstMatch(applyPlanLine)!.group(1)!;
      final blobBytes = RegExp(
        r'blobBytes=(\d+)',
      ).firstMatch(applyPlanLine)!.group(1)!;
      expect(int.parse(blobCount), 2);
      expect(int.parse(blobBytes), fileA.length + fileB.length);
      expect(execs, hasLength(1));
      expect(execs.single.command, contains('gzip -dc | tar -x'));
    },
  );

  test('cross-machine ssh flush copies home files through tar stdin', () async {
    final execs = <_RecordedExec>[];
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );
    const workRoot = '/home/alice/.local/share/teampilot';
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _RunnableClient(
          onRun: (command, stdin) {
            execs.add(_RecordedExec(command: command, stdin: stdin));
          },
        );
      },
    );
    final source = InMemoryFilesystem();
    final target = InMemoryFilesystem();
    await source.writeString('/home/alice/.claude.json', 'credentials');
    final manifest = LaunchManifest()
      ..copyFile(
        source: '/home/alice/.claude.json',
        destination: '$workRoot/.config/claude.json',
      );

    await ManifestExecutor(
      sshClientFactory: factory,
      profileById: (_) => profile,
    ).flush(
      manifest: manifest,
      targetFs: target,
      sourceFs: source,
      symlinkProjectionRoot: workRoot,
      homeRoot: '/home/alice',
      sshProfileId: profile.id,
    );

    expect(execs, hasLength(1));
    expect(
      execs.single.command,
      "mkdir -p '$workRoot' && gzip -dc | tar -x -C '$workRoot'",
    );
    final stdin = execs.single.stdin!;
    expect(stdin.length, greaterThan(2));
    expect(stdin[0], 0x1f);
    expect(stdin[1], 0x8b);
    final scriptText = utf8.decode(stdin, allowMalformed: true);
    expect(scriptText, isNot(contains('credentials')));
    final tar = GZipDecoder().decodeBytes(stdin);
    final decoded = TarDecoder().decodeBytes(tar);
    final file = decoded.findFile('.config/claude.json')!;
    expect(utf8.decode(file.content as List<int>), 'credentials');
  });

  test('ssh symlink apply replaces leftover Codex plugins directory', () async {
    if (Platform.isWindows) return;

    final tmp = await Directory.systemTemp.createTemp('tp_manifest_ln_');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    final sharedPlugins = p.join(
      tmp.path,
      'cli-defaults',
      'codex',
      '.tmp',
      'plugins',
    );
    final sessionPlugins = p.join(
      tmp.path,
      'workspace',
      'sessions',
      's1',
      'runtime',
      'codex',
      '.tmp',
      'plugins',
    );
    await Directory(sharedPlugins).create(recursive: true);
    await File(p.join(sharedPlugins, 'stamp')).writeAsString('shared');
    // Previous copyTree / nested `ln -sf` left a real dir at the link path
    // and another `plugins` dir inside it — GNU ln then errors with
    // "cannot overwrite directory".
    await Directory(p.join(sessionPlugins, 'plugins')).create(recursive: true);

    final script = ManifestExecutor.debugBuildApplyScript(
      LaunchManifest()
        ..symlink(linkPath: sessionPlugins, target: sharedPlugins),
    );
    final result = await Process.run('bash', ['-c', script]);
    expect(
      result.exitCode,
      0,
      reason: 'stderr=${result.stderr}\nstdout=${result.stdout}',
    );
    expect(
      FileSystemEntity.typeSync(sessionPlugins, followLinks: false),
      FileSystemEntityType.link,
    );
    expect(Link(sessionPlugins).targetSync(), sharedPlugins);
  });

  test('off-home bundle link seeds the shared tree once', () async {
    final execs = <_RecordedExec>[];
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );
    final factory = _recordingFactory(execs);
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    const workRoot = '/w';
    const linkPath = '$workRoot/sessions/s/runtime/claude/skills/foo';
    await sourceFs.writeString('/h/skills/installed/foo/SKILL.md', '# foo');
    final manifest = LaunchManifest()
      ..symlink(linkPath: linkPath, target: '/h/skills/installed/foo');

    await ManifestExecutor(
      sshClientFactory: factory,
      profileById: (_) => profile,
    ).flush(
      manifest: manifest,
      targetFs: workFs,
      sourceFs: sourceFs,
      sshProfileId: profile.id,
      symlinkProjectionRoot: workRoot,
      homeRoot: '/h',
    );

    expect(execs, hasLength(2));
    final script = utf8.decode(execs[0].stdin!);
    // Seeding is additive: the shared generation is never removed (a running
    // session may still read it), only the session link is replaced.
    expect(script, isNot(contains("rm -rf -- '$workRoot/.teampilot-bundles/")));
    expect(script, isNot(contains("rm -rf '$workRoot/.teampilot-bundles/")));
    expect(script, contains("ln -sfn -- '$workRoot/.teampilot-bundles/"));
    expect(script, contains("'$linkPath'"));
    final tar = TarDecoder().decodeBytes(
      GZipDecoder().decodeBytes(execs[1].stdin!),
    );
    final names = tar.files.map((f) => f.name).toList();
    expect(
      names.where((n) => n.endsWith('skills/installed/foo/SKILL.md')),
      hasLength(1),
    );
    expect(
      names.where((n) => n.endsWith('.teampilot-bundle-stamp')),
      hasLength(1),
    );
  });

  test('off-home bundle link with a matching stamp flushes one ln', () async {
    final execs = <_RecordedExec>[];
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );
    final factory = _recordingFactory(execs);
    final sourceFs = InMemoryFilesystem();
    final workFs = InMemoryFilesystem();
    const workRoot = '/w';
    const linkPath = '$workRoot/sessions/s/runtime/claude/skills/foo';
    await sourceFs.writeString('/h/skills/installed/foo/SKILL.md', '# foo');
    final manifest = LaunchManifest()
      ..symlink(linkPath: linkPath, target: '/h/skills/installed/foo');
    final executor = ManifestExecutor(
      sshClientFactory: factory,
      profileById: (_) => profile,
    );

    // Seed the work plane the way a first launch does, then re-flush.
    final seeded = await buildApplyPlan(
      manifest: manifest,
      sourceFs: sourceFs,
      workFs: workFs,
      homeRoot: '/h',
      workRoot: workRoot,
    );
    await WorkPlaneApplier(
      fs: workFs,
      blobs: seeded.blobs,
      workRoot: workRoot,
    ).apply(seeded.plan);
    final seededTree = seeded.plan.ops.whereType<ApplyTree>().single;
    expect(
      await workFs.readString('${seededTree.dest}/.teampilot-bundle-stamp'),
      isNotNull,
    );

    await executor.flush(
      manifest: manifest,
      targetFs: workFs,
      sourceFs: sourceFs,
      sshProfileId: profile.id,
      symlinkProjectionRoot: workRoot,
      homeRoot: '/h',
    );

    expect(execs, hasLength(1));
    expect(execs.single.command, 'bash -s');
    expect(
      utf8.decode(execs.single.stdin!),
      contains("ln -sfn -- '${seededTree.dest}' '$linkPath'"),
    );
  });
}

SshClientFactory _recordingFactory(List<_RecordedExec> execs) {
  return SshClientFactory(
    credentialStore: InMemorySshCredentialStore(),
    knownHostRepository: InMemorySshKnownHostRepository(),
    connector: (profile, {timeout = const Duration(seconds: 10)}) async {
      return _RunnableClient(
        onRun: (command, stdin) {
          execs.add(_RecordedExec(command: command, stdin: stdin));
        },
      );
    },
  );
}

class _RunnableClient extends SSHClient {
  _RunnableClient({this.onRun}) : super(_FakeSSHSocket(), username: 'test');

  final void Function(String command, List<int>? stdin)? onRun;

  @override
  Future<void> get authenticated => Future.value();

  @override
  Future<SSHRunResult> runWithResult(
    String command, {
    bool runInPty = false,
    bool stdout = true,
    bool stderr = true,
    Map<String, String>? environment,
    List<int>? stdin,
  }) async {
    onRun?.call(command, stdin);
    return SSHRunResult(
      output: Uint8List(0),
      stdout: Uint8List(0),
      stderr: Uint8List(0),
      exitCode: 0,
      exitSignal: null,
    );
  }

  @override
  Future<void> ping() async {}
}

class _FakeSSHSocket implements SSHSocket {
  final _inputController = StreamController<Uint8List>();
  final _doneCompleter = Completer<void>();

  @override
  Stream<Uint8List> get stream => _inputController.stream;

  @override
  StreamSink<List<int>> get sink => _NoopSink();

  @override
  Future<void> get done => _doneCompleter.future;

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
    await _inputController.close();
  }

  @override
  void destroy() {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
    unawaited(_inputController.close());
  }
}

class _NoopSink implements StreamSink<List<int>> {
  @override
  void add(List<int> data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final _ in stream) {}
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> get done async {}
}
