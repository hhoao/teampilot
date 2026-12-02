import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/teampilot_agent_copilot.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  const mapper = CopilotAcpToolCallMapper();
  const history = CopilotAiHistoryCapability();

  test('bash, view, create, and edit become bubble tools', () {
    final shell = mapper.mapToolCall(
      name: 'execute',
      title: 'bash',
      args: const {'command': 'dart test'},
    );
    final view = mapper.mapToolCall(
      name: 'read',
      title: 'view',
      args: const {
        'path': '/tmp/a.dart',
        'view_range': [10, 14],
      },
    );
    final create = mapper.mapToolCall(
      name: 'edit',
      title: 'create',
      args: const {'path': '/tmp/a.dart', 'file_text': 'x'},
    );
    final edit = mapper.mapToolCall(
      name: 'edit',
      title: 'str_replace',
      args: const {'path': '/tmp/a.dart', 'old_str': 'a', 'new_str': 'b'},
    );

    expect(shell?.toolName, 'bash');
    expect(history.shellResolver.resolve(_part(shell!))?.command, 'dart test');
    expect(view?.toolName, 'read');
    expect(history.fileResolver.resolve(_part(view!))?.path, '/tmp/a.dart');
    expect(create?.toolName, 'write');
    expect(history.editResolver.resolve(_part(create!)), isNotNull);
    expect(edit?.toolName, 'edit');
    expect(history.editResolver.resolve(_part(edit!)), isNotNull);
  });

  test('powershell is a shell call and apply_patch stays an edit', () {
    final powerShell = mapper.mapToolCall(
      name: 'execute',
      title: 'powershell',
      args: const {'command': 'Get-ChildItem'},
    );
    final patch = mapper.mapToolCall(
      name: 'edit',
      title: 'apply_patch',
      args: const {'patch': '*** Begin Patch\n*** End Patch'},
    );

    expect(powerShell?.toolName, 'bash');
    expect(
      history.shellResolver.resolve(_part(powerShell!))?.command,
      'Get-ChildItem',
    );
    expect(patch?.toolName, 'apply_patch');
  });

  test('grep, task, update_todo, and ask_user map to their cards', () {
    final grep = mapper.mapToolCall(
      name: 'search',
      title: 'grep',
      args: const {'pattern': 'foo', 'paths': ['/tmp/src']},
    );
    final task = mapper.mapToolCall(
      name: 'other',
      title: 'task',
      args: const {'prompt': 'find it', 'agent_type': 'general-purpose'},
    );
    final todo = mapper.mapToolCall(
      name: 'other',
      title: 'update_todo',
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

    expect(grep?.toolName, 'grep');
    expect(task?.toolName, 'task');
    expect(
      history.categoryResolver.resolve(_part(task!)),
      AiToolCallCategory.subagent,
    );
    expect(todo?.toolName, 'TodoWrite');
    expect(ask?.toolName, 'ask_user');
    expect(parseAskUserQuestions(ask?.args), isNotNull);
  });

  test('str_replace_editor view reads and its edit commands stay edits', () {
    final view = mapper.mapToolCall(
      name: 'read',
      title: 'str_replace_editor',
      args: const {'command': 'view', 'path': '/tmp/a.dart'},
    );
    final edit = mapper.mapToolCall(
      name: 'edit',
      title: 'str_replace_editor',
      args: const {
        'command': 'str_replace',
        'path': '/tmp/a.dart',
        'old_str': 'a',
        'new_str': 'b',
      },
    );

    expect(view?.toolName, 'read');
    expect(history.fileResolver.resolve(_part(view!))?.path, '/tmp/a.dart');
    expect(edit?.toolName, 'edit');
    expect(history.editResolver.resolve(_part(edit!)), isNotNull);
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
