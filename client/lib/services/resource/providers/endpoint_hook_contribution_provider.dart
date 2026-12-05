import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/hook/hook_event_capability.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

/// Generic managed endpoint-backed hook provider for already-built entries.
///
/// HTTP endpoint hooks (agent-status / bus-idle) are skipped when the CLI
/// [HookProviderContext.supportsHttp] is false. Those CLIs keep a native
/// plugin path instead of failing closed in the shared assembler.
class EndpointHookContributionProvider implements HookContributionProvider {
  EndpointHookContributionProvider({
    required Iterable<HookEntry> entries,
    required this.registry,
    this.providerId = 'endpoint',
  }) : entries = List.unmodifiable(entries);

  final AgentCapabilityCatalog registry;
  final List<HookEntry> entries;

  @override
  final String providerId;

  @override
  Iterable<HookContribution> provide(HookProviderContext context) => [
    for (final entry in entries)
      if (_isSupported(entry, context))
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

  bool _isSupported(HookEntry entry, HookProviderContext context) {
    if (!HookEventCapability.supports(
      entry.event,
      context.cli,
      registry: registry,
    )) {
      return false;
    }
    return entry.action is! HttpHookAction || context.supportsHttp;
  }
}

/// TeamBus idle endpoint provider; hook construction stays in the completer.
final class BusIdleHookContributionProvider
    extends EndpointHookContributionProvider {
  BusIdleHookContributionProvider({
    required MemberBusIdleEndpoint endpoint,
    required String memberId,
    required super.registry,
  }) : super(
         providerId: 'bus-idle',
         entries: const HookSeatContextCompleter().busIdleHooks(
           idle: endpoint,
           memberId: memberId,
         ),
       );
}
