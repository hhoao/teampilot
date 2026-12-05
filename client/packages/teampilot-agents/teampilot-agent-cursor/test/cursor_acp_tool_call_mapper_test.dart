import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';
import 'package:ai_message_core/ai_message_core.dart';

void main() {
  const mapper = CursorAcpToolCallMapper();
  const resolvers = CursorToolCallResolvers();

  test('Shell and StrReplace keep Cursor tool names', () {
    final shell = mapper.mapToolCall(
      name: 'execute',
      title: 'Shell',
      args: const {'command': 'pwd', 'description': 'pwd'},
    );
    final edit = mapper.mapToolCall(
      name: 'edit',
      title: 'StrReplace',
      args: const {'path': 'a.dart', 'old_string': 'a', 'new_string': 'b'},
    );

    expect(shell?.toolName, 'Shell');
    expect(resolvers.shellResolver.resolve(_part(shell!))?.command, 'pwd');
    expect(edit?.toolName, 'StrReplace');
    expect(resolvers.editResolver.resolve(_part(edit!)), isNotNull);
  });

  test('a prose execute title is not a shell command', () {
    expect(
      mapper.mapToolCall(name: 'execute', title: 'cd client && ls'),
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
