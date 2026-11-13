import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/hook_event.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/services/cli/registry/capabilities/hook_event_capability.dart';

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());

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
        HookEventCapability.nativeEvent(HookEvent.preToolUse, CliTool.claude),
        'PreToolUse',
      );
      expect(
        HookEventCapability.nativeEvent(HookEvent.stop, CliTool.flashskyai),
        'Stop',
      );
    });

    test('codex supports shellCommandRequest; claude does not', () {
      expect(
        HookEventCapability.supports(
          HookEvent.shellCommandRequest,
          CliTool.codex,
        ),
        isTrue,
      );
      expect(
        HookEventCapability.supports(
          HookEvent.shellCommandRequest,
          CliTool.claude,
        ),
        isFalse,
      );
    });

    test('subagentStart is codex + flashskyai, deliberately not claude', () {
      // flashskyai has the native start hook but no `background_tasks`
      // snapshot, so registering it is the only way its background subagents
      // get counted (its `SubagentStop` is otherwise a no-op).
      expect(
        HookEventCapability.supports(HookEvent.subagentStart, CliTool.codex),
        isTrue,
      );
      expect(
        HookEventCapability.supports(
          HookEvent.subagentStart,
          CliTool.flashskyai,
        ),
        isTrue,
      );
      // claude's Stop/SubagentStop carries an authoritative background_tasks
      // snapshot; counting children would drag post-turn work back to running.
      expect(
        HookEventCapability.supports(HookEvent.subagentStart, CliTool.claude),
        isFalse,
      );
    });

    test('cursor maps subagentStart to its camelCase native name', () {
      expect(
        HookEventCapability.supports(HookEvent.subagentStart, CliTool.cursor),
        isTrue,
      );
      expect(
        HookEventCapability.nativeEvent(
          HookEvent.subagentStart,
          CliTool.cursor,
        ),
        'subagentStart',
      );
      expect(
        HookEventCapability.nativeEvent(HookEvent.subagentStop, CliTool.cursor),
        'subagentStop',
      );
    });

    test('cursor events are lowercase with beforeSubmitPrompt', () {
      expect(
        HookEventCapability.nativeEvent(
          HookEvent.userPromptSubmit,
          CliTool.cursor,
        ),
        'beforeSubmitPrompt',
      );
      expect(
        HookEventCapability.supports(HookEvent.sessionStart, CliTool.cursor),
        isTrue,
      );
      expect(
        HookEventCapability.support(
          HookEvent.permissionRequest,
          CliTool.cursor,
        ).supported,
        isFalse,
      );
    });

    test('opencode bridge events are approximate', () {
      final support = HookEventCapability.support(
        HookEvent.preToolUse,
        CliTool.opencode,
      );
      expect(support.supported, isTrue);
      expect(support.approximate, isTrue);
      expect(support.nativeEvent, 'tool.execute.before');
    });

    test('unknown combo falls back to unsupported', () {
      expect(
        HookEventCapability.support(
          HookEvent.notification,
          CliTool.opencode,
        ).supported,
        isFalse,
      );
    });
  });
}
