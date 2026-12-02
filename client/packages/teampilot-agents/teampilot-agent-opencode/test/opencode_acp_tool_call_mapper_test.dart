import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart';

void main() {
  const mapper = OpencodeAcpToolCallMapper();
  final history = OpencodeAiHistoryCapability();

  test('execute becomes bash, never the ACP kind', () {
    final mapped = mapper.mapToolCall(
      name: 'execute',
      title: 'Run',
      args: const {'command': 'pwd'},
    );

    expect(mapped?.toolName, 'bash');
    expect(history.shellResolver.resolve(_part(mapped!))?.command, 'pwd');
  });

  test('camelCase edit args and a path alias open file cards', () {
    final edit = mapper.mapToolCall(
      name: 'edit',
      title: 'edit',
      args: const {
        'filePath': 'lib/main.dart',
        'oldString': 'a',
        'newString': 'b',
      },
    );
    final read = mapper.mapToolCall(
      name: 'read',
      title: 'read',
      args: const {'path': 'lib/main.dart'},
    );

    expect(history.editResolver.resolve(_part(edit!)), isNotNull);
    expect(history.fileResolver.resolve(_part(read!))?.path, 'lib/main.dart');
  });
}

AiToolCallPart _part(AcpMappedToolCall mapped) {
  return AiToolCallPart(
    toolCallId: 't',
    toolName: mapped.toolName,
    args: mapped.args,
  );
}
