import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/hook/hook_event_capability.dart';

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());

  group('HookEvent', () {
    test('intercepting events', () {
      expect(HookEvent.preToolUse.isIntercepting, isTrue);
      expect(HookEvent.permissionRequest.isIntercepting, isTrue);
      expect(HookEvent.shellCommandRequest.isIntercepting, isTrue);
      expect(HookEvent.stop.isIntercepting, isFalse);
      expect(HookEvent.sessionStart.isIntercepting, isFalse);
    });
  });

  group('HookEventCapability via registry', () {
    test('claude native event names are PascalCase', () {
      expect(
        HookEventCapability.nativeEvent(
          HookEvent.preToolUse,
          AgentId('claude'),
          registry: AgentCatalog.instance,
        ),
        'PreToolUse',
      );
      expect(
        HookEventCapability.nativeEvent(
          HookEvent.stop,
          AgentId('flashskyai'),
          registry: AgentCatalog.instance,
        ),
        'Stop',
      );
    });

    test('codex supports shellCommandRequest; claude does not', () {
      expect(
        HookEventCapability.supports(
          HookEvent.shellCommandRequest,
          AgentId('codex'),
          registry: AgentCatalog.instance,
        ),
        isTrue,
      );
      expect(
        HookEventCapability.supports(
          HookEvent.shellCommandRequest,
          AgentId('claude'),
          registry: AgentCatalog.instance,
        ),
        isFalse,
      );
    });

    test('subagentStart is codex + flashskyai, deliberately not claude', () {
      // flashskyai has the native start hook but no `background_tasks`
      // snapshot, so registering it is the only way its background subagents
      // get counted (its `SubagentStop` is otherwise a no-op).
      expect(
        HookEventCapability.supports(
          HookEvent.subagentStart,
          AgentId('codex'),
          registry: AgentCatalog.instance,
        ),
        isTrue,
      );
      expect(
        HookEventCapability.supports(
          HookEvent.subagentStart,
          AgentId('flashskyai'),
          registry: AgentCatalog.instance,
        ),
        isTrue,
      );
      // claude's Stop/SubagentStop carries an authoritative background_tasks
      // snapshot; counting children would drag post-turn work back to running.
      expect(
        HookEventCapability.supports(
          HookEvent.subagentStart,
          AgentId('claude'),
          registry: AgentCatalog.instance,
        ),
        isFalse,
      );
    });

    test('cursor maps subagentStart to its camelCase native name', () {
      expect(
        HookEventCapability.supports(
          HookEvent.subagentStart,
          AgentId('cursor'),
          registry: AgentCatalog.instance,
        ),
        isTrue,
      );
      expect(
        HookEventCapability.nativeEvent(
          HookEvent.subagentStart,
          AgentId('cursor'),
          registry: AgentCatalog.instance,
        ),
        'subagentStart',
      );
      expect(
        HookEventCapability.nativeEvent(
          HookEvent.subagentStop,
          AgentId('cursor'),
          registry: AgentCatalog.instance,
        ),
        'subagentStop',
      );
    });

    test('cursor events are lowercase with beforeSubmitPrompt', () {
      expect(
        HookEventCapability.nativeEvent(
          HookEvent.userPromptSubmit,
          AgentId('cursor'),
          registry: AgentCatalog.instance,
        ),
        'beforeSubmitPrompt',
      );
      expect(
        HookEventCapability.supports(
          HookEvent.sessionStart,
          AgentId('cursor'),
          registry: AgentCatalog.instance,
        ),
        isTrue,
      );
      expect(
        HookEventCapability.support(
          HookEvent.permissionRequest,
          AgentId('cursor'),
          registry: AgentCatalog.instance,
        ).supported,
        isFalse,
      );
    });

    test('opencode bridge events are approximate', () {
      final support = HookEventCapability.support(
        HookEvent.preToolUse,
        AgentId('opencode'),
        registry: AgentCatalog.instance,
      );
      expect(support.supported, isTrue);
      expect(support.approximate, isTrue);
      expect(support.nativeEvent, 'tool.execute.before');
    });

    test('unknown combo falls back to unsupported', () {
      expect(
        HookEventCapability.support(
          HookEvent.notification,
          AgentId('opencode'),
          registry: AgentCatalog.instance,
        ).supported,
        isFalse,
      );
    });
  });
}
