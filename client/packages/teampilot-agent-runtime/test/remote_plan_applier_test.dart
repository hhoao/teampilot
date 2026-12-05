import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/apply_test_support.dart';

void main() {
  test('encodes the plan and delegates to the remote endpoint', () async {
    final plan = applyPlan(root: '/remote/work', operations: const []);
    final endpoint = _RecordingEndpoint();
    final result = await RemotePlanApplier(endpoint).apply(plan);

    expect(result, same(endpoint.result));
    expect(endpoint.rootIdentity, plan.workRoot.canonical);
    expect(
      PlanCanonicalCodec.decode(
        endpoint.payload!,
        addressing: PathAddressing.posix,
      ),
      plan,
    );
  });

  test('propagates endpoint failure without a local fallback', () async {
    final plan = applyPlan(root: '/remote/work', operations: const []);
    final error = const PlanApplyException(
      'Remote unavailable',
      code: 'remote_unavailable',
    );

    await expectLater(
      RemotePlanApplier(_FailingEndpoint(error)).apply(plan),
      throwsA(same(error)),
    );
  });
}

final class _RecordingEndpoint implements RemotePlanEndpoint {
  final result = ApplyResult(
    status: ApplyStatus.completed,
    applied: const [],
    skipped: const [],
    environment: const {},
  );

  String? payload;
  String? rootIdentity;

  @override
  Future<ApplyResult> execute({
    required String payload,
    required String rootIdentity,
  }) async {
    this.payload = payload;
    this.rootIdentity = rootIdentity;
    return result;
  }
}

final class _FailingEndpoint implements RemotePlanEndpoint {
  const _FailingEndpoint(this.error);

  final PlanApplyException error;

  @override
  Future<ApplyResult> execute({
    required String payload,
    required String rootIdentity,
  }) async => throw error;
}
