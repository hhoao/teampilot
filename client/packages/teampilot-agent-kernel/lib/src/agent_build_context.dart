import 'agent_host_services.dart';
import 'environment_revision.dart';

/// Immutable inputs supplied when a descriptor builds its definition.
final class AgentBuildContext {
  const AgentBuildContext({required this.services, required this.environment});

  final AgentHostServices services;
  final EnvironmentRevision environment;
}
