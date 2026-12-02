import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';

void main() {
  const mapper = QoderAcpToolCallMapper();
  const history = QoderAiHistoryCapability();

  test('Bash and Agent keep Qoder tool identity', () {
    final bash = mapper.mapToolCall(
      name: 'Bash',
      title: 'list modules',
      args: const {'command': 'ls'},
    );
    final agent = mapper.mapToolCall(
      name: 'Agent',
      title: 'Explore repository',
      args: const {'description': 'Explore repository'},
    );

    expect(bash?.toolName, 'bash');
    expect(history.shellResolver.resolve(_part(bash!))?.command, 'ls');
    expect(agent?.toolName, 'Agent');
    expect(
      history.categoryResolver.resolve(_part(agent!)),
      AiToolCallCategory.subagent,
    );
  });

  test('a prose title does not replace a missing Qoder tool name', () {
    expect(
      mapper.mapToolCall(name: 'other', title: 'Explore repository'),
      isNull,
    );
  });
}

AiToolCallPart _part(AcpMappedToolCall mapped) {
  return AiToolCallPart(
    toolCallId: 't',
    toolName: mapped.toolName,
    args: mapped.args,
  );
}
