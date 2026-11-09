/// Agent-owned metadata. Replaces the app-side `Map<CliTool, ...>` tables
/// and the exhaustive l10n switch in the final state. Field types are
/// refined with the real domain types during Spec 1 / 1B.
final class AgentMetadata {
  const AgentMetadata({
    required this.displayName,
    required this.icon,
    required this.hookSupport,
    required this.providerPersistenceStrategy,
    required this.usageCategory,
    required this.transport,
  });

  final String displayName;
  final String icon;
  final Map<String, Set<String>> hookSupport;
  final String providerPersistenceStrategy;
  final String usageCategory;
  final Set<String> transport;
}
