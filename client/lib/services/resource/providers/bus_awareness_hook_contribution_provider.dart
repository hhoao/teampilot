import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/cli/registry/capabilities/hook_event_capability.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../cli/registry/agent_ports/agent_catalog.dart';

/// Mixed TeamBus SessionStart awareness (Superpowers-style additionalContext).
///
/// OpenCode has no `sessionStart`; this provider contributes nothing there.
/// OpenCode injects the same protocol via `teampilot-bus-awareness.js`.
final class BusAwarenessHookContributionProvider
    implements HookContributionProvider {
  const BusAwarenessHookContributionProvider();

  @override
  String get providerId => 'bus-awareness';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final member = context.member;
    if (member == null || !member.isValid) return const [];
    if (!HookEventCapability.supports(HookEvent.sessionStart, context.cli)) {
      return const [];
    }
    final entries = const HookSeatContextCompleter().busAwarenessHooks(
      member: member,
      hook: AgentCatalog.instance.capability<HookCapability>(context.cli),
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
