import 'hook_contribution_provider.dart';
import 'resource_origin.dart';
import '../hook/hook_entry.dart';

/// Adapts entries already resolved from the user library (for example by a
/// launch staging facade) without resolving or materializing them again.
final class UserHookContributionProvider implements HookContributionProvider {
  UserHookContributionProvider({
    required Iterable<HookEntry> entries,
    this.originKind = ResourceOriginKind.workspace,
    this.providerId = 'user-library',
  }) : entries = List.unmodifiable(entries);

  final List<HookEntry> entries;
  final ResourceOriginKind originKind;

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
          kind: originKind,
          sourceId: entry.id,
        ),
      ),
  ];
}
