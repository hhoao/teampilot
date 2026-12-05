import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';

void main() {
  const mapper = AntigravityAcpToolCallMapper();
  const history = AntigravityAiHistoryCapability();

  test(
    'view_file, run_command, and replace_file_content keep native names',
    () {
      final read = mapper.mapToolCall(
        name: 'other',
        title: 'view_file',
        args: const {'AbsolutePath': '/tmp/a.dart'},
      );
      final shell = mapper.mapToolCall(
        name: 'execute',
        title: 'run_command',
        args: const {'CommandLine': 'pwd'},
      );
      final edit = mapper.mapToolCall(
        name: 'edit',
        title: 'replace_file_content',
        args: const {
          'TargetFile': 'a.dart',
          'TargetContent': 'a',
          'ReplacementContent': 'b',
        },
      );

      expect(read?.toolName, 'view_file');
      expect(history.fileResolver.resolve(_part(read!))?.path, '/tmp/a.dart');
      expect(shell?.toolName, 'run_command');
      expect(history.shellResolver.resolve(_part(shell!))?.command, 'pwd');
      expect(edit?.toolName, 'replace_file_content');
      expect(history.editResolver.resolve(_part(edit!)), isNotNull);
      expect(
        history.categoryResolver.resolve(_part(read)),
        AiToolCallCategory.read,
      );
    },
  );

  test('an ACP kind without an Antigravity tool name stays unmapped', () {
    expect(
      mapper.mapToolCall(
        name: 'execute',
        title: 'Run tests',
        args: const {'command': 'pwd'},
      ),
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
