import 'dart:convert';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/apply_test_support.dart';

void main() {
  test(
    'interprets all twelve operations in order with shared codecs',
    () async {
      final fileSystem = MemoryFileSystem();
      fileSystem.directories.add('/work/shared');
      fileSystem.directories.add('/external/shared');
      fileSystem.files['/work/removed'] = Uint8List.fromList([1]);
      final runner = RecordingStepRunner();
      final json = planBlob(utf8.encode('{"nested":{"left":1}}'));
      final jsonPatch = planBlob(utf8.encode('{"nested":{"right":2}}'));
      final toml = planBlob(utf8.encode('left = 1'));
      final tomlPatch = planBlob(utf8.encode('right = 2'));
      final text = planBlob(utf8.encode('hello'));
      final bytes = planBlob([0, 255, 1]);
      final script = planBlob(utf8.encode('#!/bin/sh\nexit 0\n'));
      final plan = applyPlan(
        root: '/work',
        blobs: [json, jsonPatch, toml, tomlPatch, text, bytes, script],
        operations: [
          WriteJson(
            id: 'json',
            path: rel('config.json'),
            blobDigest: json.digest,
          ),
          MergeJson(
            id: 'json-merge',
            path: rel('config.json'),
            blobDigest: jsonPatch.digest,
          ),
          WriteToml(
            id: 'toml',
            path: rel('config.toml'),
            blobDigest: toml.digest,
          ),
          MergeToml(
            id: 'toml-merge',
            path: rel('config.toml'),
            blobDigest: tomlPatch.digest,
          ),
          WriteText(id: 'text', path: rel('text.txt'), blobDigest: text.digest),
          WriteBytes(
            id: 'bytes',
            path: rel('bytes.bin'),
            blobDigest: bytes.digest,
          ),
          LinkDirectory(id: 'link', path: rel('linked'), target: rel('shared')),
          MaterializeDirectory(
            id: 'materialize',
            path: rel('materialized'),
            source: rooted('/external/shared'),
          ),
          RemovePath(id: 'remove', path: rel('removed')),
          WriteScript(
            id: 'script',
            path: rel('script.sh'),
            blobDigest: script.digest,
          ),
          AddEnvironment(id: 'env', name: 'FIRST', value: 'one'),
          RunArtifactStep(
            id: 'step',
            stepId: 'install',
            idempotencyKey: 'install-1',
            environment: const {'SECOND': 'two'},
          ),
        ],
      );

      final result = await PlanInterpreter(
        fileSystem: fileSystem,
        codec: const DartConfigFormatCodec(),
        stepRunner: runner,
      ).apply(plan);

      expect(result.status, ApplyStatus.completed);
      expect(result.applied.map((entry) => entry.operationId), [
        'json',
        'json-merge',
        'toml',
        'toml-merge',
        'text',
        'bytes',
        'link',
        'materialize',
        'remove',
        'script',
        'env',
        'step',
      ]);
      expect(
        jsonDecode(
          utf8.decode((await fileSystem.readBytes('/work/config.json'))!),
        ),
        {
          'nested': {'left': 1, 'right': 2},
        },
      );
      expect(
        const DartConfigFormatCodec().decodeToml(
          (await fileSystem.readBytes('/work/config.toml'))!,
        ),
        {'left': 1, 'right': 2},
      );
      expect(await fileSystem.readBytes('/work/text.txt'), text.bytes);
      expect(await fileSystem.readBytes('/work/bytes.bin'), bytes.bytes);
      expect(await fileSystem.readLink('/work/linked'), 'shared');
      expect(
        await fileSystem.readLink('/work/materialized'),
        '/external/shared',
      );
      expect(
        await fileSystem.stat('/work/removed'),
        isA<AgentFileStat>().having((s) => s.exists, 'exists', false),
      );
      expect(await fileSystem.readBytes('/work/script.sh'), script.bytes);
      expect(result.environment, {'FIRST': 'one'});
      expect(runner.calls.single.environment, {
        'FIRST': 'one',
        'SECOND': 'two',
      });
    },
  );

  test('operation failure is structured and stops later operations', () async {
    final fileSystem = MemoryFileSystem()..writeError = StateError('disk full');
    final blob = planBlob([1]);
    final interpreter = PlanInterpreter(
      fileSystem: fileSystem,
      codec: const DartConfigFormatCodec(),
      stepRunner: RecordingStepRunner(),
    );
    await expectLater(
      interpreter.apply(
        applyPlan(
          root: '/work',
          blobs: [blob],
          operations: [
            WriteText(id: 'first', path: rel('first'), blobDigest: blob.digest),
            WriteText(
              id: 'second',
              path: rel('second'),
              blobDigest: blob.digest,
            ),
          ],
        ),
      ),
      throwsA(
        isA<PlanApplyException>()
            .having((error) => error.code, 'code', 'operation_failed')
            .having((error) => error.message, 'message', contains('first')),
      ),
    );
    expect(fileSystem.writes, ['/work/first']);
  });

  test('preflights every path before the first write', () async {
    final fileSystem = MemoryFileSystem();
    fileSystem.directories.add('/outside');
    fileSystem.links['/work/escape'] = '/outside';
    final blob = planBlob([1]);
    final interpreter = PlanInterpreter(
      fileSystem: fileSystem,
      codec: const DartConfigFormatCodec(),
      stepRunner: RecordingStepRunner(),
    );

    await expectLater(
      interpreter.apply(
        applyPlan(
          root: '/work',
          blobs: [blob],
          operations: [
            WriteBytes(id: 'safe', path: rel('safe'), blobDigest: blob.digest),
            WriteBytes(
              id: 'escape',
              path: rel('escape/file'),
              blobDigest: blob.digest,
            ),
          ],
        ),
      ),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'path_escape',
        ),
      ),
    );
    expect(fileSystem.writes, isEmpty);
    expect(fileSystem.files, isEmpty);
  });

  test('link target must be an existing directory inside the root', () async {
    final fileSystem = MemoryFileSystem();
    final interpreter = PlanInterpreter(
      fileSystem: fileSystem,
      codec: const DartConfigFormatCodec(),
      stepRunner: RecordingStepRunner(),
    );
    await expectLater(
      interpreter.apply(
        applyPlan(
          root: '/work',
          operations: [
            LinkDirectory(
              id: 'link',
              path: rel('linked'),
              target: rel('missing'),
            ),
          ],
        ),
      ),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'invalid_link_target',
        ),
      ),
    );
  });

  test(
    'materialize falls back to a recursive copy without link support',
    () async {
      final fileSystem = MemoryFileSystem()..linkSupported = false;
      fileSystem.directories.add('/external/skill');
      fileSystem.directories.add('/external/skill/nested');
      fileSystem.files['/external/skill/SKILL.md'] = Uint8List.fromList([1, 2]);
      fileSystem.files['/external/skill/nested/run.sh'] = Uint8List.fromList([
        3,
      ]);
      final interpreter = PlanInterpreter(
        fileSystem: fileSystem,
        codec: const DartConfigFormatCodec(),
        stepRunner: RecordingStepRunner(),
      );

      await interpreter.apply(
        applyPlan(
          root: '/work',
          operations: [
            MaterializeDirectory(
              id: 'materialize',
              path: rel('skills/copied'),
              source: rooted('/external/skill'),
            ),
          ],
        ),
      );

      expect(await fileSystem.readLink('/work/skills/copied'), isNull);
      expect(await fileSystem.readBytes('/work/skills/copied/SKILL.md'), [
        1,
        2,
      ]);
      expect(await fileSystem.readBytes('/work/skills/copied/nested/run.sh'), [
        3,
      ]);
    },
  );
}
