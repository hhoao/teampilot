import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/resource/providers/endpoint_hook_contribution_provider.dart';
import 'package:teampilot/services/resource/providers/runtime_event_hook_contribution_provider.dart';
import 'package:teampilot/services/resource/providers/bus_awareness_hook_contribution_provider.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());
  const assembler = HookAssembler();

  test('bus awareness contributes sessionStart for Claude', () async {
    const member = TeamMemberConfig(id: 'implementer', name: 'Implementer');
    final result = await assembler.assemble(
      context: HookProviderContext(
        cli: const AgentId('claude'),
        member: member,
      ),
      providers: [
        BusAwarenessHookContributionProvider(registry: AgentCatalog.instance),
      ],
    );
    expect(result.entries.map((entry) => entry.event), [
      HookEvent.sessionStart,
    ]);
    expect(result.entries.single.id, 'teampilot-bus-awareness-sessionStart');
  });

  test('bus awareness contributes nothing for OpenCode', () async {
    const member = TeamMemberConfig(id: 'implementer', name: 'Implementer');
    final result = await assembler.assemble(
      context: HookProviderContext(
        cli: const AgentId('opencode'),
        member: member,
        supportsHttp: false,
      ),
      providers: [
        BusAwarenessHookContributionProvider(registry: AgentCatalog.instance),
      ],
    );
    expect(result.entries, isEmpty);
    expect(result.assembly.errors, isEmpty);
  });

  test('filters unsupported managed endpoint events for Cursor', () async {
    final result = await assembler.assemble(
      context: HookProviderContext(cli: const AgentId('cursor')),
      providers: [
        BusIdleHookContributionProvider(
          registry: AgentCatalog.instance,
          endpoint: const MemberBusIdleEndpoint(url: 'http://127.0.0.1:1/idle'),
          memberId: 'm1',
        ),
      ],
    );

    expect(result.entries.map((entry) => entry.event), [HookEvent.stop]);
  });

  test(
    'skips managed HTTP endpoint hooks when the CLI does not support HTTP',
    () async {
      final result = await assembler.assemble(
        context: HookProviderContext(
          cli: const AgentId('opencode'),
          supportsHttp: false,
        ),
        providers: [
          RuntimeEventHookContributionProvider(
            registry: AgentCatalog.instance,
            endpoint: const MemberAgentStatusEndpoint(
              url: 'http://127.0.0.1:1/agent-status',
            ),
            memberId: 'm1',
          ),
          BusIdleHookContributionProvider(
            registry: AgentCatalog.instance,
            endpoint: const MemberBusIdleEndpoint(
              url: 'http://127.0.0.1:1/idle',
            ),
            memberId: 'm1',
          ),
        ],
      );

      // HTTP endpoint hooks are dropped for CLIs whose native config cannot
      // express them, while OpenCode's runtime plugin materialization stays:
      // it is contributed through this same profile assembly step
      // (NativePluginHookAction), not as an HTTP hook.
      expect(result.entries.map((entry) => entry.id), [
        'teampilot-runtime-event-plugin',
      ]);
      expect(result.entries.single.action, isA<NativePluginHookAction>());
      expect(result.assembly.errors, isEmpty);
    },
  );
}
