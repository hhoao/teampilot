import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';
import '../capabilities/hook_support_capability.dart';
import 'hook_json_dialect.dart';

abstract interface class HookImportCapability implements AgentCapability {
  HookJsonDialect get dialect;
  HookSupportCapability get hookSupport;
}

final class StaticHookImportCapability implements HookImportCapability {
  const StaticHookImportCapability({
    required this.dialect,
    required this.hookSupport,
  });

  @override
  final HookJsonDialect dialect;

  @override
  final HookSupportCapability hookSupport;
}
