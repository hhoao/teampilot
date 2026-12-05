import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/hook/hook_event_capability.dart';

/// Contributes capability-owned runtime HookEntry values to the shared hook
/// assembly. It never writes CLI config or scripts itself.
final class RuntimeEventHookContributionProvider
    implements HookContributionProvider {
  RuntimeEventHookContributionProvider({
    required this.endpoint,
    required this.memberId,
    required AgentCapabilityCatalog registry,
  }) : _registry = registry;

  final MemberAgentStatusEndpoint endpoint;
  final String memberId;
  final AgentCapabilityCatalog _registry;

  @override
  String get providerId => 'runtime-event';

  @override
  Iterable<HookContribution> provide(HookProviderContext context) {
    final capability = _registry.capability<RuntimeEventCapability>(
      context.cli,
    );
    if (capability == null) return const [];
    final entries = capability.managedHookEntries(
      RuntimeEventHookContext(
        endpoint: endpoint,
        memberId: memberId,
        hookSupport: HookEventCapability.supportFor(
          context.cli,
          registry: _registry,
        ),
      ),
    );
    return [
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
  }

  bool _isSupported(HookEntry entry, HookProviderContext context) {
    if (entry.action is NativePluginHookAction) return true;
    return HookEventCapability.supports(
          entry.event,
          context.cli,
          registry: _registry,
        ) &&
        (entry.action is! HttpHookAction || context.supportsHttp);
  }
}
