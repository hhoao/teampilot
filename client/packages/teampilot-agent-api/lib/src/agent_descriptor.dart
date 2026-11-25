import 'agent_context.dart';
import 'agent_definition.dart';
import 'agent_metadata.dart';
import 'capabilities/cli_executable_capability.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Immutable package manifest item for one agent.
///
/// Pre-boot discovery can read identity, metadata and executable policy without
/// constructing home-plane runtime services. The full definition is created
/// exactly once by the runtime assembler.
abstract interface class AgentDescriptor {
  AgentId get id;
  AgentMetadata get metadata;

  CliExecutableCapability createExecutableCapability();

  AgentDefinition createDefinition(AgentContext context);
}
