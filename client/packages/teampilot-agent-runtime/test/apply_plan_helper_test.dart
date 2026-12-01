import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import '../bin/apply_plan_helper.dart';
import 'support/apply_test_support.dart';

void main() {
  test(
    'local and real helper produce identical trees, env, and replay',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'apply-plan-parity-',
      );
      addTearDown(() => temporary.delete(recursive: true));
      final localRoot = await Directory(
        p.join(temporary.path, 'local'),
      ).create();
      final helperRoot = await Directory(
        p.join(temporary.path, 'helper'),
      ).create();
      for (final root in [localRoot, helperRoot]) {
        await Directory(p.join(root.path, 'shared')).create();
        await Directory(p.join(root.path, 'removed')).create();
        await File(
          p.join(root.path, 'removed', 'file'),
        ).writeAsString('remove');
      }
      final external = await Directory(
        p.join(temporary.path, 'external'),
      ).create();
      await File(p.join(external.path, 'SKILL.md')).writeAsString('skill');
      await File(p.join(external.path, 'copy.txt')).writeAsString('copy');
      final json = planBlob(utf8.encode('{"left":1}'));
      final patch = planBlob(utf8.encode('{"right":2}'));
      final text = planBlob(utf8.encode('hello'));
      final bytes = planBlob([0, 255]);
      final script = planBlob(utf8.encode('#!/bin/sh\nexit 0\n'));
      final operations = <ConfigOperation>[
        WriteJson(
          id: 'json',
          path: _rel('config.json'),
          blobDigest: json.digest,
        ),
        MergeJson(
          id: 'merge',
          path: _rel('config.json'),
          blobDigest: patch.digest,
        ),
        WriteText(id: 'text', path: _rel('text.txt'), blobDigest: text.digest),
        WriteBytes(
          id: 'bytes',
          path: _rel('bytes.bin'),
          blobDigest: bytes.digest,
        ),
        LinkDirectory(id: 'link', path: _rel('linked'), target: _rel('shared')),
        MaterializeDirectory(
          id: 'materialize',
          path: _rel('materialized'),
          source: _rooted(external.path),
        ),
        RemovePath(id: 'remove', path: _rel('removed')),
        WriteScript(
          id: 'script',
          path: _rel('script.sh'),
          blobDigest: script.digest,
        ),
        AddEnvironment(id: 'env', name: 'MODE', value: 'test'),
        EnsureDirectory(id: 'ensure', path: _rel('nested/dir')),
        RenamePath(
          id: 'rename',
          from: _rel('text.txt'),
          to: _rel('nested/renamed.txt'),
        ),
        SymlinkPath(
          id: 'symlink',
          path: _rel('shared-link'),
          target: SymlinkTarget.parse(
            'shared',
            addressing: PathAddressing.posix,
          ),
        ),
        CopyFile(
          id: 'copy-file',
          source: _rooted(p.join(external.path, 'copy.txt')),
          path: _rel('copied.txt'),
        ),
        CopyDirectory(
          id: 'copy-directory',
          source: _rooted(external.path),
          path: _rel('copied-dir'),
        ),
      ];
      final localPlan = applyPlan(
        root: localRoot.path,
        addressing: _addressing,
        operations: operations,
        blobs: [json, patch, text, bytes, script],
      );
      final helperPlan = applyPlan(
        root: helperRoot.path,
        addressing: _addressing,
        operations: operations,
        blobs: [json, patch, text, bytes, script],
      );
      final localApplier = LocalPlanApplier(
        fileSystem: IoFileSystem(),
        codec: const DartConfigFormatCodec(),
        stepRunner: const UnsupportedArtifactStepRunner(),
        journal: FileApplyJournalStore(p.join(temporary.path, 'local-journal')),
        namespace: 'local',
      );
      final helperApplier = RemotePlanApplier(
        ProcessRemotePlanEndpoint(
          journalDirectory: p.join(temporary.path, 'helper-journal'),
        ),
      );

      final local = await localApplier.apply(localPlan);
      final remote = await helperApplier.apply(helperPlan);
      final localReplay = await localApplier.apply(localPlan);
      final remoteReplay = await helperApplier.apply(helperPlan);

      expect(local.toJson(), remote.toJson());
      expect(local.environment, remote.environment);
      expect(localReplay.skipped, remoteReplay.skipped);
      expect(localReplay.applied, isEmpty);
      expect(remoteReplay.applied, isEmpty);
      expect(await _treeHash(localRoot), await _treeHash(helperRoot));
      // POSIX mode bits; `chmod` is a no-op on Windows, which reports every
      // file as 0666 regardless of what the helper asks for.
      if (!Platform.isWindows) {
        expect(
          File(p.join(localRoot.path, 'script.sh')).statSync().mode & 0x1FF,
          0x1A4,
        );
      }
    },
  );

  test(
    'helper remove unlinks a symlink to a directory without touching target',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'apply-plan-remove-link-',
      );
      addTearDown(() => temporary.delete(recursive: true));
      final target = await Directory(
        p.join(temporary.path, 'app-agents'),
      ).create();
      final keep = await File(
        p.join(target.path, 'keep.txt'),
      ).writeAsString('keep');
      final link = Link(p.join(temporary.path, 'agents'))
        ..createSync(target.path);

      // Mirrors a per-workspace `config/<cli>/agents` inheritance link: a
      // symlink whose target is a directory. Removing it must unlink the link
      // (File.delete follows the link and fails with EISDIR on the target dir).
      await IoFileSystem().removePath(link.path, recursive: true);

      expect(Link(link.path).existsSync(), isFalse);
      expect(Directory(target.path).existsSync(), isTrue);
      expect(File(keep.path).readAsStringSync(), 'keep');
    },
  );

  test('helper rejects a missing blob before writing', () async {
    final temporary = await Directory.systemTemp.createTemp(
      'apply-plan-missing-blob-',
    );
    addTearDown(() => temporary.delete(recursive: true));
    final root = await Directory(p.join(temporary.path, 'root')).create();
    final plan = applyPlan(
      root: root.path,
      addressing: _addressing,
      operations: [
        WriteBytes(id: 'write', path: _rel('file'), blobDigest: '0' * 64),
      ],
    );

    final result = await _runHelper(
      root: root.path,
      journal: p.join(temporary.path, 'journal'),
      payload: jsonEncode({
        'protocolVersion': helperProtocolVersion,
        'digest': plan.digest,
        'rootIdentity': root.path,
        'plan': jsonDecode(PlanCanonicalCodec.encode(plan)),
      }),
    );

    expect(result.exitCode, 1);
    expect(
      ((jsonDecode(result.stdout) as Map)['diagnostics'] as List)
          .single['code'],
      'missing_blob',
    );
    expect(File(p.join(root.path, 'file')).existsSync(), false);
  });

  test('helper binds the plan work root to the provisioned root', () async {
    final temporary = await Directory.systemTemp.createTemp(
      'apply-plan-root-bind-',
    );
    addTearDown(() => temporary.delete(recursive: true));
    final root = await Directory(p.join(temporary.path, 'root')).create();
    final outside = await Directory(p.join(temporary.path, 'outside')).create();
    final blob = planBlob([1]);
    final plan = applyPlan(
      root: outside.path,
      addressing: _addressing,
      blobs: [blob],
      operations: [
        WriteBytes(id: 'write', path: _rel('file'), blobDigest: blob.digest),
      ],
    );

    final result = await _runHelper(
      root: root.path,
      journal: p.join(temporary.path, 'journal'),
      payload: jsonEncode({
        'protocolVersion': helperProtocolVersion,
        'digest': plan.digest,
        'rootIdentity': root.path,
        'plan': jsonDecode(PlanCanonicalCodec.encode(plan)),
      }),
    );

    expect(result.exitCode, 1);
    expect(
      ((jsonDecode(result.stdout) as Map)['diagnostics'] as List)
          .single['code'],
      'root_mismatch',
    );
    expect(File(p.join(outside.path, 'file')).existsSync(), false);
  });

  test('concurrent helper processes serialize journal replay', () async {
    final temporary = await Directory.systemTemp.createTemp(
      'apply-plan-concurrent-',
    );
    addTearDown(() => temporary.delete(recursive: true));
    final root = await Directory(p.join(temporary.path, 'root')).create();
    final blob = planBlob([1]);
    final plan = applyPlan(
      root: root.path,
      addressing: _addressing,
      blobs: [blob],
      operations: [
        WriteBytes(id: 'write', path: _rel('file'), blobDigest: blob.digest),
      ],
    );
    final payload = jsonEncode({
      'protocolVersion': helperProtocolVersion,
      'digest': plan.digest,
      'rootIdentity': root.path,
      'plan': jsonDecode(PlanCanonicalCodec.encode(plan)),
    });
    final journal = p.join(temporary.path, 'journal');

    final responses = await Future.wait([
      _runHelper(root: root.path, journal: journal, payload: payload),
      _runHelper(root: root.path, journal: journal, payload: payload),
    ]);

    expect(responses.map((response) => response.exitCode), [0, 0]);
    final results = responses.map(
      (response) => jsonDecode(response.stdout) as Map<String, Object?>,
    );
    expect(results.expand((result) => result['applied'] as List), hasLength(1));
    expect(results.expand((result) => result['skipped'] as List), ['write']);
    expect(await File(p.join(root.path, 'file')).readAsBytes(), blob.bytes);
  });

  test(
    'helper returns structured failures for malformed and mismatched input',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'apply-plan-errors-',
      );
      addTearDown(() => temporary.delete(recursive: true));
      final root = await Directory(p.join(temporary.path, 'root')).create();
      final plan = applyPlan(
        root: root.path,
        addressing: _addressing,
        operations: const [],
      );

      final malformed = await _runHelper(
        root: root.path,
        journal: p.join(temporary.path, 'journal'),
        payload: '{broken',
      );
      expect(malformed.exitCode, 1);
      expect((jsonDecode(malformed.stdout) as Map)['status'], 'failed');

      final mismatched = await _runHelper(
        root: root.path,
        journal: p.join(temporary.path, 'journal'),
        payload: jsonEncode({
          'protocolVersion': helperProtocolVersion,
          'digest': plan.digest,
          'rootIdentity': '/wrong-root',
          'plan': jsonDecode(PlanCanonicalCodec.encode(plan)),
        }),
      );
      expect(mismatched.exitCode, 1);
      expect(
        ((jsonDecode(mismatched.stdout) as Map)['diagnostics'] as List)
            .single['code'],
        'root_mismatch',
      );

      final wrongVersion = await _runHelper(
        root: root.path,
        journal: p.join(temporary.path, 'journal'),
        payload: jsonEncode({
          'protocolVersion': 99,
          'digest': plan.digest,
          'rootIdentity': root.path,
          'plan': jsonDecode(PlanCanonicalCodec.encode(plan)),
        }),
      );
      expect(wrongVersion.exitCode, 1);
      expect(
        ((jsonDecode(wrongVersion.stdout) as Map)['diagnostics'] as List)
            .single['code'],
        'unsupported_version',
      );
    },
  );
}

final PathAddressing _addressing = Platform.isWindows
    ? PathAddressing.windows
    : PathAddressing.posix;

RelativePath _rel(String spelled) =>
    RelativePath.parse(spelled, addressing: _addressing);

RootedPath _rooted(String spelled) =>
    RootedPath.inPlane(spelled, addressing: _addressing);

Future<({int exitCode, String stdout})> _runHelper({
  required String root,
  required String journal,
  required String payload,
}) async {
  final process = await Process.start(Platform.resolvedExecutable, [
    'run',
    'bin/apply_plan_helper.dart',
    '--root',
    root,
    '--journal',
    journal,
  ], workingDirectory: Directory.current.path);
  process.stdin.write(payload);
  await process.stdin.close();
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  final exitCode = await process.exitCode;
  expect(await errors, isEmpty);
  return (exitCode: exitCode, stdout: await output);
}

Future<String> _treeHash(Directory root) async {
  final entries = <String>[];
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    final relative = p.relative(entity.path, from: root.path);
    if (entity is File) {
      entries.add(
        'file:$relative:${sha256.convert(await entity.readAsBytes())}',
      );
    } else if (entity is Link) {
      entries.add('link:$relative:${await entity.target()}');
    } else if (entity is Directory) {
      entries.add('dir:$relative');
    }
  }
  entries.sort();
  return sha256.convert(utf8.encode(entries.join('\n'))).toString();
}

final class ProcessRemotePlanEndpoint implements RemotePlanEndpoint {
  ProcessRemotePlanEndpoint({required this.journalDirectory});

  final String journalDirectory;

  @override
  Future<ApplyResult> execute({
    required String payload,
    required String rootIdentity,
  }) async {
    final result = await _runHelper(
      root: rootIdentity,
      journal: journalDirectory,
      payload: jsonEncode({
        'protocolVersion': helperProtocolVersion,
        'digest': PlanCanonicalCodec.decode(
          payload,
          addressing: _addressing,
        ).digest,
        'rootIdentity': rootIdentity,
        'plan': jsonDecode(payload),
      }),
    );
    final json = jsonDecode(result.stdout);
    if (json is! Map<String, Object?>) {
      throw const PlanApplyException(
        'Invalid helper response',
        code: 'helper_failed',
      );
    }
    if (result.exitCode != 0 && result.exitCode != 2) {
      throw PlanApplyException(
        'Remote helper failed',
        code: ((json['diagnostics'] as List).single as Map)['code'] as String,
      );
    }
    return ApplyResult(
      status: ApplyStatus.values.byName(json['status'] as String),
      applied: [
        for (final raw in json['applied'] as List)
          AppliedOperation(
            operationId: (raw as Map)['id'] as String,
            path: raw['path'] as String?,
            contentSha256: raw['sha256'] as String?,
          ),
      ],
      skipped: List<String>.from(json['skipped'] as List),
      environment: Map<String, String>.from(json['environment'] as Map),
    );
  }
}
