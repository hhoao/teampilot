import 'package:teampilot_common/teampilot_common.dart';

import 'agent_build_context.dart';
import 'agent_definition.dart';
import 'agent_manifest.dart';
import 'executable_policy.dart';

/// Immutable package entry used by pre-boot discovery and runtime assembly.
abstract interface class AgentDescriptor {
  AgentId get id;
  AgentManifest get manifest;

  ExecutablePolicy createExecutablePolicy();

  AgentDefinition createDefinition(AgentBuildContext context);
}
