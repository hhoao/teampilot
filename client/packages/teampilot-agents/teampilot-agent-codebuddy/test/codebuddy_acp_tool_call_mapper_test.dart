import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';

void main() {
  const mapper = CodebuddyAcpToolCallMapper();
  const history = CodebuddyAiHistoryCapability();
  const command = 'cd /tmp && dart test';

  test('Bash, Read, Edit, and Write become bubble tools', () {
    final shell = mapper.mapToolCall(
      name: 'execute',
      title: 'Bash',
      args: const {'command': command, 'description': 'Run tests'},
    );
    final read = mapper.mapToolCall(
      name: 'read',
      title: 'Read /tmp/file.dart',
      args: const {'file_path': '/tmp/file.dart'},
    );
    final edit = mapper.mapToolCall(
      name: 'edit',
      title: 'Edit /tmp/file.dart',
      args: const {
        'file_path': '/tmp/file.dart',
        'old_string': 'a',
        'new_string': 'b',
      },
    );
    final write = mapper.mapToolCall(
      name: 'edit',
      title: 'Write /tmp/file.dart',
      args: const {'file_path': '/tmp/file.dart', 'content': 'b'},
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
  });

  test('a backticked command title still maps through its command arg', () {
    final mapped = mapper.mapToolCall(
      name: 'execute',
      title: '`$command`',
      args: const {'command': command, 'description': 'Run tests'},
    );

    expect(mapped?.toolName, 'bash');
    expect(history.shellResolver.resolve(_part(mapped!))?.command, command);
  });

  test('Grep maps to the search card and Find stays unmapped', () {
    final grep = mapper.mapToolCall(
      name: 'search',
      title: 'grep -n "enum HookEvent" /tmp/src',
      args: const {
        'pattern': 'enum HookEvent',
        'path': '/tmp/src',
        'output_mode': 'content',
      },
    );

    expect(grep?.toolName, 'grep');
    expect(
      history.categoryResolver.resolve(_part(grep!)),
      AiToolCallCategory.read,
    );
    expect(
      mapper.mapToolCall(
        name: 'search',
        title: 'Find /tmp/src **/*.dart',
        args: const {'pattern': '**/*.dart', 'path': '/tmp/src'},
      ),
      isNull,
    );
  });

  test('TaskCreate, TaskUpdate, and the subagent tool map to cards', () {
    final create = mapper.mapToolCall(
      name: 'other',
      title: 'TaskCreate',
      args: const {
        'subject': 'Write tests',
        'description': 'Add tests',
        'activeForm': 'Writing tests',
      },
    );
    final update = mapper.mapToolCall(
      name: 'other',
      title: 'TaskUpdate',
      args: const {'taskId': '1', 'status': 'completed'},
    );
    final task = mapper.mapToolCall(
      name: 'other',
      title: 'general-purpose',
      args: const {
        'description': 'Explore',
        'prompt': 'find it',
        'subagent_type': 'general-purpose',
      },
    );

    expect(create?.toolName, 'TaskCreate');
    expect(
      history.categoryResolver.resolve(_part(create!)),
      AiToolCallCategory.task,
    );
    expect(update?.toolName, 'TaskUpdate');
    expect(
      history.categoryResolver.resolve(_part(update!)),
      AiToolCallCategory.task,
    );
    expect(task?.toolName, 'task');
    expect(
      history.categoryResolver.resolve(_part(task!)),
      AiToolCallCategory.subagent,
    );
  });

  test('TodoWrite maps from its todos list and stored names stay idempotent', () {
    final todo = mapper.mapToolCall(
      name: 'other',
      title: 'TodoWrite',
      args: const {
        'todos': [
          {'content': 'Task 1', 'status': 'pending'},
        ],
      },
    );
    final stored = mapper.mapToolCall(
      name: 'bash',
      title: 'bash',
      args: const {'command': 'ls'},
    );

    expect(todo?.toolName, 'TodoWrite');
    expect(
      history.categoryResolver.resolve(_part(todo!)),
      AiToolCallCategory.task,
    );
    expect(stored?.toolName, 'bash');
  });

  test('TaskOutput, Skill, and a call without identifying args stay unmapped', () {
    expect(
      mapper.mapToolCall(
        name: 'other',
        title: 'TaskOutput',
        args: const {'task_id': 'abc', 'block': false},
      ),
      isNull,
    );
    expect(
      mapper.mapToolCall(
        name: 'other',
        title: 'Skill',
        args: const {'skill': 'finishing-a-development-branch'},
      ),
      isNull,
    );
    expect(
      mapper.mapToolCall(name: 'execute', title: 'Run tests'),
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
