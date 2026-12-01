import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

final class RemotePlanApplier implements PlanApplier {
  const RemotePlanApplier(this.endpoint);

  final RemotePlanEndpoint endpoint;

  @override
  Future<ApplyResult> apply(ApplyPlan plan) => endpoint.execute(
    payload: PlanCanonicalCodec.encode(plan),
    rootIdentity: plan.workRoot.canonical,
  );
}
