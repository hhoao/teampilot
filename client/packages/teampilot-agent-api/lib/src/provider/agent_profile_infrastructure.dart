import '../agent_ports.dart';

/// Host-side metadata/settings writer used by headless and session-home code.
abstract interface class AgentProfileInfrastructure {
  String get flashskyaiLlmConfigFile;

  Future<Map<String, Object?>> metadataWithTrustedProjects({
    required String metadataPath,
    required Map<String, Object?> defaultMetadata,
    required Map<String, Object?> defaultProjectConfig,
    required Iterable<String> directories,
  });
}

/// Factory registry for [AgentProfileInfrastructure]; the app installs it at
/// bootstrap so packages can resolve the host implementation from storage.
final class AgentProfileInfrastructureHost {
  AgentProfileInfrastructureHost._();

  static AgentProfileInfrastructure Function(AgentHomeStorage storage)? _factory;

  static void installFactory(
    AgentProfileInfrastructure Function(AgentHomeStorage storage) factory,
  ) {
    _factory = factory;
  }

  static AgentProfileInfrastructure of(AgentHomeStorage storage) {
    final factory = _factory;
    if (factory == null) {
      throw StateError(
        'No AgentProfileInfrastructure factory installed; run through AppAgentPorts.build.',
      );
    }
    return factory(storage);
  }
}
