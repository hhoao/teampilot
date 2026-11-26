import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/apply_test_support.dart';

void main() {
  test('rejects unsafe operation paths before any write', () async {
    final paths = [
      '',
      '.',
      '..',
      '../outside',
      'a/../outside',
      './a',
      '/absolute',
      r'C:\outside',
      r'\\server\share',
      'nul\u0000file',
      'CON',
      'nul.txt',
    ];
    for (final path in paths) {
      final fileSystem = MemoryFileSystem();
      final interpreter = PlanInterpreter(
        fileSystem: fileSystem,
        codec: const DartConfigFormatCodec(),
        stepRunner: RecordingStepRunner(),
      );
      final blob = planBlob([1]);
      final plan = applyPlan(
        root: '/work',
        operations: [
          WriteBytes(id: 'write', path: path, blobDigest: blob.digest),
        ],
        blobs: [blob],
      );
      await expectLater(
        interpreter.apply(plan),
        throwsA(
          isA<PlanApplyException>().having(
            (error) => error.code,
            'code',
            anyOf('invalid_path', 'path_escape'),
          ),
        ),
        reason: path,
      );
      expect(fileSystem.writes, isEmpty, reason: path);
    }
  });

  test('applies Windows path rules explicitly', () async {
    final fileSystem = MemoryFileSystem(
      root: r'C:\work',
      pathStyle: PlanPathStyle.windows,
    );
    final sandbox = ApplyPathSandbox(
      fileSystem: fileSystem,
      plan: applyPlan(
        root: r'C:\work',
        pathStyle: PlanPathStyle.windows,
        operations: const [],
      ),
    );
    await sandbox.validatePlan();
    expect(
      await sandbox.resolve(r'config\agent.json'),
      r'C:\work\config\agent.json',
    );
    await expectLater(
      sandbox.resolve(r'..\outside'),
      throwsA(isA<PlanApplyException>()),
    );
    await expectLater(
      sandbox.resolve(r'D:\outside'),
      throwsA(isA<PlanApplyException>()),
    );
  });

  test('rejects symlink parent escape before writing', () async {
    final fileSystem = MemoryFileSystem();
    fileSystem.directories.add('/outside');
    await fileSystem.createLink(target: '/outside', linkPath: '/work/escape');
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
          operations: [
            WriteText(
              id: 'write',
              path: 'escape/file',
              blobDigest: blob.digest,
            ),
          ],
          blobs: [blob],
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
  });

  test(
    'rejects missing blobs and unsupported versions before writes',
    () async {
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
            operations: const [
              WriteText(id: 'write', path: 'file', blobDigest: 'missing'),
            ],
          ),
        ),
        throwsA(
          isA<PlanApplyException>().having(
            (error) => error.code,
            'code',
            'missing_blob',
          ),
        ),
      );
      await expectLater(
        interpreter.apply(
          applyPlan(root: '/work', protocolVersion: 99, operations: const []),
        ),
        throwsA(
          isA<PlanApplyException>().having(
            (error) => error.code,
            'code',
            'unsupported_version',
          ),
        ),
      );
      expect(fileSystem.writes, isEmpty);
    },
  );

  test('checks every precondition before executing operations', () async {
    final fileSystem = MemoryFileSystem();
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
          preconditions: const [PathExists(path: 'required')],
          operations: [
            WriteText(id: 'write', path: 'file', blobDigest: blob.digest),
          ],
          blobs: [blob],
        ),
      ),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'precondition_failed',
        ),
      ),
    );
    expect(fileSystem.writes, isEmpty);
  });
}
