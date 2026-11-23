import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Adapts already-created managed HookEntry values without materializing them.
final class ManagedHookContributionProvider
    implements HookContributionProvider {
  ManagedHookContributionProvider({
    required Iterable<HookEntry> entries,
    this.providerId = 'managed',
  }) : entries = List.unmodifiable(entries);

  final List<HookEntry> entries;

  @override
  final String providerId;

  @override
  Iterable<HookContribution> provide(HookProviderContext context) => [
    for (final entry in entries)
      HookContribution(
        sourceId: entry.id,
        entry: entry,
        origin: ContributionOrigin(
          providerId: providerId,
          kind: ResourceOriginKind.managed,
          sourceId: entry.id,
        ),
      ),
  ];
}
