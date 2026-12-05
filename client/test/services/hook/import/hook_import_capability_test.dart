import 'package:teampilot_common/teampilot_common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

HookEvent? mapEvent(AgentId cli, String nativeEvent) => AgentCatalog.instance
    .capability<HookImportCapability>(cli)
    ?.hookSupport
    .eventForNativeName(nativeEvent);

void main() {
  test('claude maps PascalCase names', () {
    expect(mapEvent(AgentId('claude'), 'PreToolUse'), HookEvent.preToolUse);
    expect(mapEvent(AgentId('claude'), 'StopFailure'), HookEvent.stopFailure);
    expect(mapEvent(AgentId('claude'), 'Notification'), HookEvent.notification);
    expect(mapEvent(AgentId('claude'), 'PostCompact'), isNull);
  });

  test('codex maps the events declared by its hook support', () {
    expect(mapEvent(AgentId('codex'), 'PreToolUse'), HookEvent.preToolUse);
    expect(
      mapEvent(AgentId('codex'), 'PostToolUseFailure'),
      HookEvent.postToolUseFailure,
    );
    expect(mapEvent(AgentId('codex'), 'StopFailure'), HookEvent.stopFailure);
    expect(mapEvent(AgentId('codex'), 'Notification'), HookEvent.notification);
    expect(mapEvent(AgentId('codex'), 'PostCompact'), isNull);
  });

  test('cursor maps lowercase names', () {
    expect(
      mapEvent(AgentId('cursor'), 'beforeSubmitPrompt'),
      HookEvent.userPromptSubmit,
    );
    expect(mapEvent(AgentId('cursor'), 'preToolUse'), HookEvent.preToolUse);
    expect(
      mapEvent(AgentId('cursor'), 'beforeShellExecution'),
      HookEvent.shellCommandRequest,
    );
    expect(
      mapEvent(AgentId('cursor'), 'subagentStart'),
      HookEvent.subagentStart,
    );
    expect(mapEvent(AgentId('cursor'), 'afterAgentResponse'), isNull);
  });

  test('import support comes from each agent capability', () {
    expect(mapEvent(AgentId('flashskyai'), 'Stop'), HookEvent.stop);
    expect(mapEvent(const AgentId('opencode'), 'PreToolUse'), isNull);
    expect(
      mapEvent(AgentId('flashskyai'), 'SubagentStart'),
      HookEvent.subagentStart,
    );
    expect(mapEvent(AgentId('claude'), 'SubagentStart'), isNull);
  });
}
