/// Marks an [AgentDefinition] implementation for build-time registration.
final class TeampilotAgent {
  const TeampilotAgent({
    required this.id,
    required this.displayName,
    required this.icon,
  });

  final String id;
  final String displayName;
  final String icon;
}

/// Marks the bundle manifest library and declares the fallback agent id.
final class AgentManifest {
  const AgentManifest({required this.defaultId});

  final String defaultId;
}
