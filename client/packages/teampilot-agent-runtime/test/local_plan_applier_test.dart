import 'dart:async';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/apply_test_support.dart';

void main() {
  test('repeat apply skips verified completed operations', () async {
    final fileSystem = MemoryFileSystem();
    final journal = MemoryJournalStore();
    final blob = planBlob([1, 2, 3]);
    final plan = applyPlan(
      root: '/work',
      blobs: [blob],
      operations: [
        WriteBytes(id: 'write', path: rel('file'), blobDigest: blob.digest),
        AddEnvironment(id: 'env', name: 'MODE', value: 'test'),
      ],
    );
    final applier = LocalPlanApplier(
      fileSystem: fileSystem,
      codec: const DartConfigFormatCodec(),
      stepRunner: RecordingStepRunner(),
      journal: journal,
      namespace: 'first',
    );

    final first = await applier.apply(plan);
    final second = await applier.apply(plan);

    expect(first.applied.map((entry) => entry.operationId), ['write', 'env']);
    expect(second.applied, isEmpty);
    expect(second.skipped, ['write', 'env']);
    expect(second.environment, {'MODE': 'test'});
    expect(fileSystem.writes, ['/work/file']);
    expect(
      journal.keys.every((key) => key.startsWith('first:/work:${plan.digest}')),
      true,
    );
  });

  test(
    'preconditions describe initial state and do not block replay',
    () async {
      for (final removes in [false, true]) {
        final fileSystem = MemoryFileSystem();
        if (removes) {
          fileSystem.files['/work/file'] = Uint8List.fromList([0]);
        }
        final blob = planBlob([1]);
        final plan = applyPlan(
          root: '/work',
          blobs: [blob],
          preconditions: [
            if (removes)
              PathExists(path: rel('file'))
            else
              PathAbsent(path: rel('file')),
          ],
          operations: [
            if (removes)
              RemovePath(id: 'change', path: rel('file'))
            else
              WriteBytes(
                id: 'change',
                path: rel('file'),
                blobDigest: blob.digest,
              ),
          ],
        );
        final applier = LocalPlanApplier(
          fileSystem: fileSystem,
          codec: const DartConfigFormatCodec(),
          stepRunner: RecordingStepRunner(),
          journal: MemoryJournalStore(),
          namespace: 'local',
        );

        final first = await applier.apply(plan);
        final replay = await applier.apply(plan);

        expect(first.status, ApplyStatus.completed);
        expect(replay.status, ApplyStatus.completed);
        expect(replay.applied, isEmpty);
        expect(replay.skipped, ['change']);
      }
    },
  );

  test('replays an unfinished atomic write after a crash', () async {
    final fileSystem = MemoryFileSystem();
    final journal = MemoryJournalStore();
    final blob = planBlob([1]);
    final plan = applyPlan(
      root: '/work',
      blobs: [blob],
      operations: [
        WriteBytes(id: 'write', path: rel('file'), blobDigest: blob.digest),
      ],
    );
    fileSystem.writeError = StateError('crash');
    final applier = LocalPlanApplier(
      fileSystem: fileSystem,
      codec: const DartConfigFormatCodec(),
      stepRunner: RecordingStepRunner(),
      journal: journal,
      namespace: 'local',
    );
    await expectLater(applier.apply(plan), throwsA(isA<PlanApplyException>()));
    expect(journal.entries.values.single.single.completed, false);

    fileSystem.writeError = null;
    final result = await applier.apply(plan);
    expect(result.applied.single.operationId, 'write');
    expect(await fileSystem.readBytes('/work/file'), blob.bytes);
  });

  test('detects completed content drift instead of skipping', () async {
    final fileSystem = MemoryFileSystem();
    final journal = MemoryJournalStore();
    final blob = planBlob([1]);
    final plan = applyPlan(
      root: '/work',
      blobs: [blob],
      operations: [
        WriteBytes(id: 'write', path: rel('file'), blobDigest: blob.digest),
      ],
    );
    final applier = LocalPlanApplier(
      fileSystem: fileSystem,
      codec: const DartConfigFormatCodec(),
      stepRunner: RecordingStepRunner(),
      journal: journal,
      namespace: 'local',
    );
    await applier.apply(plan);
    fileSystem.files['/work/file'] = Uint8List.fromList([9]);
    await expectLater(
      applier.apply(plan),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'journal_drift',
        ),
      ),
    );
  });

  test(
    'unfinished non-idempotent operations require explicit recovery',
    () async {
      for (final operation in <ConfigOperation>[
        RemovePath(id: 'remove', path: rel('missing')),
        LinkDirectory(id: 'link', path: rel('linked'), target: rel('shared')),
        MaterializeDirectory(
          id: 'materialize',
          path: rel('materialized'),
          source: rooted('/external/shared'),
        ),
        RunArtifactStep(id: 'step', stepId: 'install', idempotencyKey: 'key-1'),
      ]) {
        final fileSystem = MemoryFileSystem();
        final journal = MemoryJournalStore();
        final plan = applyPlan(root: '/work', operations: [operation]);
        final key = 'local:/work:${plan.digest}';
        journal.entries[key] = [
          ApplyJournalEntry(
            planDigest: plan.digest,
            operationId: operation.id,
            completed: false,
          ),
        ];
        final result = await LocalPlanApplier(
          fileSystem: fileSystem,
          codec: const DartConfigFormatCodec(),
          stepRunner: RecordingStepRunner(),
          journal: journal,
          namespace: 'local',
        ).apply(plan);
        expect(result.status, ApplyStatus.needsRecovery);
        expect(result.diagnostics.single.code, 'needs_recovery');
        expect(fileSystem.writes, isEmpty);
      }
    },
  );

  test('serializes concurrent applies for the same journal key', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final runner = RecordingStepRunner(
      onRun: () {
        started.complete();
        return release.future;
      },
    );
    final plan = applyPlan(
      root: '/work',
      operations: [
        RunArtifactStep(id: 'step', stepId: 'install', idempotencyKey: 'key-1'),
      ],
    );
    final applier = LocalPlanApplier(
      fileSystem: MemoryFileSystem(),
      codec: const DartConfigFormatCodec(),
      stepRunner: runner,
      journal: MemoryJournalStore(),
      namespace: 'local',
    );

    final first = applier.apply(plan);
    await started.future;
    final second = applier.apply(plan);
    expect(runner.calls, hasLength(1));
    release.complete();
    final results = await Future.wait([first, second]);

    expect(runner.calls, hasLength(1));
    expect(results.expand((result) => result.applied), hasLength(1));
    expect(results.expand((result) => result.skipped), ['step']);
  });

  test('journal failure prevents operation execution', () async {
    final fileSystem = MemoryFileSystem();
    final blob = planBlob([1]);
    final applier = LocalPlanApplier(
      fileSystem: fileSystem,
      codec: const DartConfigFormatCodec(),
      stepRunner: RecordingStepRunner(),
      journal: MemoryJournalStore()..failOnAppend = true,
      namespace: 'local',
    );
    await expectLater(
      applier.apply(
        applyPlan(
          root: '/work',
          blobs: [blob],
          operations: [
            WriteBytes(id: 'write', path: rel('file'), blobDigest: blob.digest),
          ],
        ),
      ),
      throwsStateError,
    );
    expect(fileSystem.writes, isEmpty);
  });

  test('journal keys isolate namespace and canonical root', () async {
    final firstJournal = MemoryJournalStore();
    final secondJournal = MemoryJournalStore();
    final blob = planBlob([1]);
    final plan = applyPlan(
      root: '/work',
      blobs: [blob],
      operations: [
        WriteBytes(id: 'write', path: rel('file'), blobDigest: blob.digest),
      ],
    );
    for (final entry in [(firstJournal, 'one'), (secondJournal, 'two')]) {
      await LocalPlanApplier(
        fileSystem: MemoryFileSystem(),
        codec: const DartConfigFormatCodec(),
        stepRunner: RecordingStepRunner(),
        journal: entry.$1,
        namespace: entry.$2,
      ).apply(plan);
    }
    expect(
      firstJournal.keys.toSet().single,
      isNot(secondJournal.keys.toSet().single),
    );
  });
}
