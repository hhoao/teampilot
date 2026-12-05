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
