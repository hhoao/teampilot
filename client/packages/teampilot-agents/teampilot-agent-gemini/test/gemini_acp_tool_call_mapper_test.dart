import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  const mapper = GeminiAcpToolCallMapper();
  const history = GeminiAiHistoryCapability();

  test('documented shell, file, edit, and search tools become bubbles', () {
    final shell = mapper.mapToolCall(
      name: 'execute',
      title: 'run_shell_command',
      args: const {'command': 'dart test'},
    );
    final read = mapper.mapToolCall(
      name: 'read',
      title: 'read_file',
      args: const {'path': '/tmp/a.dart', 'offset': 1, 'limit': 5},
    );
    final write = mapper.mapToolCall(
      name: 'edit',
      title: 'write_file',
      args: const {'path': '/tmp/a.dart', 'content': 'x'},
    );
    final edit = mapper.mapToolCall(
      name: 'edit',
      title: 'replace',
      args: const {
        'file_path': '/tmp/a.dart',
        'old_string': 'a',
        'new_string': 'b',
      },
    );
    final grep = mapper.mapToolCall(
      name: 'search',
      title: 'search_file_content',
      args: const {'pattern': 'foo', 'path': '.', 'include': '*.dart'},
    );

    expect(shell?.toolName, 'bash');
    expect(history.shellResolver.resolve(_part(shell!))?.command, 'dart test');
    expect(read?.toolName, 'read');
    expect(history.fileResolver.resolve(_part(read!))?.path, '/tmp/a.dart');
    expect(write?.toolName, 'write');
    expect(history.editResolver.resolve(_part(write!)), isNotNull);
    expect(edit?.toolName, 'edit');
    expect(history.editResolver.resolve(_part(edit!)), isNotNull);
    expect(grep?.toolName, 'grep');
  });

  test('write_todos and ask_user keep their payloads', () {
    final todo = mapper.mapToolCall(
      name: 'other',
      title: 'write_todos',
      args: const {
        'todos': [
          {'content': 'Task 1', 'status': 'pending'},
        ],
      },
    );
    final ask = mapper.mapToolCall(
      name: 'other',
      title: 'ask_user',
      args: const {
        'questions': [
          {
            'question': 'Pick a language',
            'options': ['Dart', 'Rust'],
          },
        ],
      },
    );

    expect(todo?.toolName, 'TodoWrite');
    expect(
      history.categoryResolver.resolve(_part(todo!)),
      AiToolCallCategory.task,
    );
    expect(ask?.toolName, 'ask_user');
    expect(parseAskUserQuestions(ask?.args), isNotNull);
  });

  test('a tool missing its identifying args stays unmapped', () {
    expect(
      mapper.mapToolCall(
        name: 'execute',
        title: 'run_shell_command',
        args: const {},
      ),
      isNull,
    );
    expect(
      mapper.mapToolCall(
        name: 'edit',
        title: 'replace',
        args: const {'file_path': '/tmp/a.dart'},
      ),
      isNull,
    );
  });

  test('an ACP kind with a prose title stays unmapped', () {
    expect(
      mapper.mapToolCall(
        name: 'execute',
        title: 'Run tests',
        args: const {'command': 'dart test'},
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
