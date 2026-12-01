import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/apply_test_support.dart';

void main() {
  test('rejects a POSIX external source that was spelled for Windows', () async {
    // `\` is a legal POSIX filename character, so the value type cannot reject
    // this; the sandbox still has to, because a materialised source with a
    // backslash is always a producer that spelled the path for Windows.
    final sandbox = ApplyPathSandbox(
      fileSystem: MemoryFileSystem(),
      plan: applyPlan(
        root: '/work',
        operations: [
          CopyFile(
            id: 'copy',
            source: RootedPath.inPlane(
              r'/ext\dir\file',
              addressing: PathAddressing.posix,
            ),
            path: RelativePath.parse('a', addressing: PathAddressing.posix),
          ),
        ],
      ),
    );
    expect(
      () => sandbox.validatePlan(),
      throwsA(isA<PlanApplyException>()),
    );
  });

  test('applies Windows path rules explicitly', () async {
    final fileSystem = MemoryFileSystem(
      root: r'C:\work',
      addressing: PathAddressing.windows,
    );
    final sandbox = ApplyPathSandbox(
      fileSystem: fileSystem,
      plan: applyPlan(
        root: r'C:\work',
        addressing: PathAddressing.windows,
        operations: const [],
      ),
    );
    await sandbox.validatePlan();
    expect(
      (await sandbox.resolve(
        RelativePath.parse(
          r'config\agent.json',
          addressing: PathAddressing.windows,
        ),
      )).canonical,
      r'C:\work\config\agent.json',
    );
  });

  test('rejects symlink parent escape before writing', () async {
    final fileSystem = MemoryFileSystem();
    fileSystem.directories.add('/outside');
    await fileSystem.createSymlink(
      target: '/outside',
      linkPath: '/work/escape',
    );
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
              path: rel('escape/file'),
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
            operations: [
              WriteText(id: 'write', path: rel('file'), blobDigest: 'missing'),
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
          preconditions: [PathExists(path: rel('required'))],
          operations: [
            WriteText(id: 'write', path: rel('file'), blobDigest: blob.digest),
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
