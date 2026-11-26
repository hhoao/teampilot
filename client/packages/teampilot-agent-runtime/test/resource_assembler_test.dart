import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/apply_test_support.dart';

void main() {
  test('preserves request order, provider order, and provenance', () async {
    final calls = <String>[];
    final assembler = NeutralResourceAssembler([
      _Provider('one', calls),
      _Provider('two', calls),
    ]);
    final snapshot = await assembler.assemble(
      target: _target,
      configRoot: '/config',
      requests: [
        ResourceRequest(id: 'a', kind: ResourceKind.skill),
        ResourceRequest(id: 'b', kind: ResourceKind.prompt),
      ],
    );

    expect(calls, ['one:a', 'two:a', 'one:b', 'two:b']);
    expect(snapshot.contributions.map((entry) => entry.id), [
      'one:a',
      'two:a',
      'one:b',
      'two:b',
    ]);
    expect(snapshot.contributions.first.provenance.sourceId, 'one');
    expect(snapshot.pathStyle, PlanPathStyle.posix);
    expect(snapshot.hasErrors, false);
  });

  test('reports unsupported requests and provider failures', () async {
    final snapshot =
        await NeutralResourceAssembler([
          _Provider('one', [], fail: true),
        ]).assemble(
          target: _target,
          configRoot: '/config',
          requests: [ResourceRequest(id: 'missing', kind: ResourceKind.mcp)],
        );
    expect(snapshot.diagnostics.map((entry) => entry.code), [
      'resource_provider_failed',
      'resource_unsupported',
    ]);
    expect(snapshot.hasErrors, true);
    expect(
      () => const ConfigPlanBuilder().build(snapshot),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'resource_snapshot_invalid',
        ),
      ),
    );
  });

  test('reports explicit conflicts and duplicate contribution ids', () async {
    final snapshot =
        await NeutralResourceAssembler([
          _Provider('one', [], conflictKey: 'same'),
          _Provider('two', [], conflictKey: 'same', duplicateId: true),
          _Provider('three', [], conflictKey: 'same'),
        ]).assemble(
          target: _target,
          configRoot: '/config',
          requests: [ResourceRequest(id: 'a', kind: ResourceKind.skill)],
        );
    expect(snapshot.diagnostics.map((entry) => entry.code), [
      'duplicate_resource_id',
      'resource_conflict',
    ]);
    expect(snapshot.diagnostics.last.conflict?.key, 'same');
    expect(snapshot.contributions, hasLength(2));
  });

  test(
    'builder lowers ordered operations and deduplicates identical blobs',
    () {
      final blob = planBlob([1, 2]);
      final snapshot = ResourceSnapshot(
        targetId: 'target',
        configRoot: '/config',
        pathStyle: PlanPathStyle.posix,
        contributions: [
          ResourceContribution(
            id: 'one',
            requestId: 'a',
            provenance: const ResourceProvenance(
              sourceId: 'one',
              kind: ResourceKind.skill,
            ),
            config: ApplyPlan(
              workRoot: '/logical',
              pathStyle: PlanPathStyle.posix,
              operations: [
                WriteText(id: 'first', path: 'a', blobDigest: blob.digest),
              ],
              blobs: [blob],
            ),
          ),
          ResourceContribution(
            id: 'two',
            requestId: 'b',
            provenance: const ResourceProvenance(
              sourceId: 'two',
              kind: ResourceKind.prompt,
            ),
            config: ApplyPlan(
              workRoot: '/logical',
              pathStyle: PlanPathStyle.posix,
              operations: [
                WriteText(id: 'second', path: 'b', blobDigest: blob.digest),
              ],
              blobs: [
                PlanBlob.fromBytes([1, 2]),
              ],
            ),
          ),
        ],
      );

      final plan = const ConfigPlanBuilder().build(snapshot);
      expect(plan.workRoot, '/config');
      expect(plan.operations.map((entry) => entry.id), ['first', 'second']);
      expect(plan.blobs, hasLength(1));
    },
  );

  test('builder rejects duplicate operation ids', () {
    final blob = planBlob([1]);
    final snapshot = ResourceSnapshot(
      targetId: 'target',
      configRoot: '/config',
      pathStyle: PlanPathStyle.posix,
      contributions: [
        for (final id in ['one', 'two'])
          ResourceContribution(
            id: id,
            requestId: id,
            provenance: ResourceProvenance(
              sourceId: id,
              kind: ResourceKind.skill,
            ),
            config: ApplyPlan(
              workRoot: '/logical',
              pathStyle: PlanPathStyle.posix,
              operations: [
                WriteText(id: 'same', path: id, blobDigest: blob.digest),
              ],
              blobs: [blob],
            ),
          ),
      ],
    );
    expect(
      () => const ConfigPlanBuilder().build(snapshot),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'invalid_operation_id',
        ),
      ),
    );
  });
}

final _target = WorkTargetRef(
  id: 'target',
  kind: WorkTargetKind.local,
  path: '/work',
  pathStyle: PlanPathStyle.posix,
);

final class _Provider implements ResourceProvider {
  _Provider(
    this.id,
    this.calls, {
    this.fail = false,
    this.conflictKey,
    this.duplicateId = false,
  });

  final String id;
  final List<String> calls;
  final bool fail;
  final String? conflictKey;
  final bool duplicateId;

  @override
  Future<List<ResourceContribution>> provide(ResourceRequest request) async {
    calls.add('$id:${request.id}');
    if (fail) throw StateError('provider unavailable');
    return [
      ResourceContribution(
        id: duplicateId ? 'one:${request.id}' : '$id:${request.id}',
        requestId: request.id,
        provenance: ResourceProvenance(
          sourceId: id,
          kind: request.kind,
          origin: 'test',
        ),
        conflictKey: conflictKey,
        config: ApplyPlan(
          workRoot: '/logical',
          pathStyle: PlanPathStyle.posix,
          operations: const [],
        ),
      ),
    ];
  }
}
