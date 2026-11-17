import 'package:teampilot_common/teampilot_common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/hook/import/hook_event_name_mapper.dart';

void main() {
  test('claude maps PascalCase names', () {
    expect(
      HookEventNameMapper.map(AgentId('claude'), 'PreToolUse'),
      HookEvent.preToolUse,
    );
    expect(
      HookEventNameMapper.map(AgentId('claude'), 'StopFailure'),
      HookEvent.stopFailure,
    );
    expect(
      HookEventNameMapper.map(AgentId('claude'), 'Notification'),
      HookEvent.notification,
    );
    expect(HookEventNameMapper.map(AgentId('claude'), 'PostCompact'), isNull);
  });

  test(
    'codex maps its subset (no PostToolUseFailure/StopFailure/Notification)',
    () {
      expect(
        HookEventNameMapper.map(AgentId('codex'), 'PreToolUse'),
        HookEvent.preToolUse,
      );
      expect(
        HookEventNameMapper.map(AgentId('codex'), 'PostToolUseFailure'),
        isNull,
      );
      expect(HookEventNameMapper.map(AgentId('codex'), 'PostCompact'), isNull);
    },
  );

  test(
    'cursor maps lowercase names incl beforeShellExecution approximation',
    () {
      expect(
        HookEventNameMapper.map(AgentId('cursor'), 'beforeSubmitPrompt'),
        HookEvent.userPromptSubmit,
      );
      expect(
        HookEventNameMapper.map(AgentId('cursor'), 'preToolUse'),
        HookEvent.preToolUse,
      );
      expect(
        HookEventNameMapper.map(AgentId('cursor'), 'beforeShellExecution'),
        HookEvent.shellCommandRequest,
      );
      expect(
        HookEventNameMapper.map(AgentId('cursor'), 'subagentStart'),
        HookEvent.subagentStart,
      );
      expect(
        HookEventNameMapper.map(AgentId('cursor'), 'afterAgentResponse'),
        isNull,
      );
    },
  );

  test('flashskyai shares claude table; opencode unsupported', () {
    expect(
      HookEventNameMapper.map(AgentId('flashskyai'), 'Stop'),
      HookEvent.stop,
    );
    expect(
      HookEventNameMapper.map(const AgentId('opencode'), 'PreToolUse'),
      isNull,
    );
  });

  test('flashskyai maps SubagentStart; claude does not', () {
    expect(
      HookEventNameMapper.map(AgentId('flashskyai'), 'SubagentStart'),
      HookEvent.subagentStart,
    );
    expect(
      HookEventNameMapper.map(AgentId('flashskyai'), 'SubagentStop'),
      HookEvent.subagentStop,
    );
    // claude never registers the start half (background_tasks covers it).
    expect(HookEventNameMapper.map(AgentId('claude'), 'SubagentStart'), isNull);
  });
}
