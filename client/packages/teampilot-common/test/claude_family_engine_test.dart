import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('parseClaudeCompatibleJsonl merges streamed partials by message.id', () {
    final messages = parseClaudeCompatibleJsonl(
      '{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"hi"}]}}\n'
      '{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"there"}]}}\n',
      fallbackId: () => 'f',
    );
    expect(messages, hasLength(1));
    expect(messages.first.role, AiRole.assistant);
  });

  test('ClaudeFamilyAgentStatusNormalizer maps PreToolUse to working', () {
    final event = const ClaudeFamilyAgentStatusNormalizer().normalize({
      'hook_event_name': 'PreToolUse',
      'tool_name': 'Bash',
    });
    expect(event?.state, AgentSeatAttention.working);
  });

  test('shared tool-call resolver keys are exported', () {
    expect(SharedToolCallResolverKeys.editToolNames, contains('edit'));
    expect(const SharedToolCallResolvers(), isNotNull);
  });
}
