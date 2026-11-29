import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/hook/hook_event_capability.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

/// Mixed TeamBus SessionStart awareness (Superpowers-style additionalContext).
///
/// OpenCode has no `sessionStart`; this provider contributes nothing there.
/// OpenCode injects the same protocol via `teampilot-bus-awareness.js`.
final class BusAwarenessHookContributionProvider
    implements HookContributionProvider {
  const BusAwarenessHookContributionProvider({required this.registry});

  final AgentCapabilityCatalog registry;

  @override
  String get providerId => 'bus-awareness';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final member = context.member;
    if (member == null || !member.isValid) return const [];
    if (!HookEventCapability.supports(
      HookEvent.sessionStart,
      context.cli,
      registry: registry,
    )) {
      return const [];
    }
    final entries = const HookSeatContextCompleter().busAwarenessHooks(
      member: member,
      hook: registry.capability<HookCapability>(context.cli),
    );
    return [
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
}
