import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'apply_plan.dart';
import 'launch_intent.dart';
import 'resource_plan.dart';
import 'spawn_plan.dart';

abstract interface class LaunchPreflight {
  Future<List<AgentDiagnostic>> check(
    LaunchIntent intent,
    AgentManifest manifest,
  );
}

abstract interface class SpawnPlanContributor {
  SpawnPlan build(LaunchIntent intent, ConfigPlan config);
}
