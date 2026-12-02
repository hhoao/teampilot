import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  const mapper = GrokAcpToolCallMapper();
  const history = GrokAiHistoryCapability();
  const command = 'cd /tmp && dart test';

  test('Bash, ReadFile, SearchReplace, and Write become bubble tools', () {
    final shell = mapper.mapToolCall(
      name: 'Execute `$command`',
      title: 'Execute `$command`',
      args: const {
        'variant': 'Bash',
        'command': command,
        'description': 'Run tests',
        'is_background': false,
      },
    );
    final read = mapper.mapToolCall(
      name: 'Read `/tmp/file.dart`',
      title: 'Read `/tmp/file.dart`',
      args: const {'variant': 'ReadFile', 'target_file': '/tmp/file.dart'},
    );
    final edit = mapper.mapToolCall(
      name: 'Edit `/tmp/file.dart`',
      title: 'Edit `/tmp/file.dart`',
      args: const {
        'variant': 'SearchReplace',
        'file_path': '/tmp/file.dart',
        'old_string': '',
        'new_string': 'b',
      },
    );
    final write = mapper.mapToolCall(
      name: 'Write `/tmp/file.dart`',
      title: 'Write `/tmp/file.dart`',
      args: const {
        'variant': 'Write',
        'file_path': '/tmp/file.dart',
        'content': 'b',
      },
    );

    expect(shell?.toolName, 'bash');
    expect(history.shellResolver.resolve(_part(shell!))?.command, command);
    expect(read?.toolName, 'read');
    expect(history.fileResolver.resolve(_part(read!))?.path, '/tmp/file.dart');
    expect(edit?.toolName, 'edit');
    expect(history.editResolver.resolve(_part(edit!)), isNotNull);
    expect(write?.toolName, 'write');
    expect(history.editResolver.resolve(_part(write!)), isNotNull);
    expect(
      history.categoryResolver.resolve(_part(shell)),
      AiToolCallCategory.command,
    );
    expect(
      history.categoryResolver.resolve(_part(read)),
      AiToolCallCategory.read,
    );
    expect(
      history.categoryResolver.resolve(_part(edit)),
      AiToolCallCategory.edit,
    );
  });

  test('Updating plan with variant TodoWrite becomes the todo card', () {
    final mapped = mapper.mapToolCall(
      name: 'Updating plan',
      title: 'Updating plan',
      args: const {
        'variant': 'TodoWrite',
        'merge': false,
        'todos': [
          {'content': 'Task 1', 'status': 'completed'},
        ],
      },
    );

    expect(mapped?.toolName, 'TodoWrite');
    expect(
      history.categoryResolver.resolve(_part(mapped!)),
      AiToolCallCategory.task,
    );
  });

  test('Task becomes a subagent and AskUserQuestion keeps its questions', () {
    final task = mapper.mapToolCall(
      name: 'Implement Task 1',
      title: 'Implement Task 1',
      args: const {
        'variant': 'Task',
        'description': 'Implement Task 1 scaffold',
        'prompt': 'do the scaffold',
      },
    );
    final ask = mapper.mapToolCall(
      name: 'Ask: pick one',
      title: 'Ask: pick one',
      args: const {
        'variant': 'AskUserQuestion',
        'questions': [
          {
            'question': 'Pick a language',
            'options': ['Dart', 'Rust'],
          },
        ],
      },
    );

    expect(task?.toolName, 'task');
    expect(
      history.categoryResolver.resolve(_part(task!)),
      AiToolCallCategory.subagent,
    );
    expect(ask?.toolName, 'AskUserQuestion');
    expect(parseAskUserQuestions(ask?.args), isNotNull);
  });

  test('Grep maps to the search card and a missing pattern stays unmapped', () {
    final mapped = mapper.mapToolCall(
      name: 'enum HookEvent',
      title: 'enum HookEvent',
      args: const {
        'variant': 'Grep',
        'pattern': 'enum HookEvent',
        'path': '/tmp/src',
      },
    );
    expect(mapped?.toolName, 'grep');
    expect(
      history.categoryResolver.resolve(_part(mapped!)),
      AiToolCallCategory.read,
    );
    expect(
      mapper.mapToolCall(
        name: 'search',
        title: 'search',
        args: const {'variant': 'Grep'},
      ),
      isNull,
    );
  });

  test('TaskOutput and a prose title stay unmapped', () {
    expect(
      mapper.mapToolCall(
        name: '[subagent:general-purpose] Fix Task 8',
        title: '[subagent:general-purpose] Fix Task 8',
        args: const {
          'variant': 'TaskOutput',
          'task_ids': ['01a23457'],
        },
      ),
      isNull,
    );
    expect(mapper.mapToolCall(name: 'execute', title: 'Run tests'), isNull);
  });

  test('a stored TodoWrite name stays a todo card without variant', () {
    final mapped = mapper.mapToolCall(
      name: 'TodoWrite',
      title: 'TodoWrite',
      args: const {
        'merge': true,
        'todos': [
          {'content': 'Task 9', 'status': 'pending'},
        ],
      },
    );

    expect(mapped?.toolName, 'TodoWrite');
    expect(
      history.categoryResolver.resolve(_part(mapped!)),
      AiToolCallCategory.task,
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
