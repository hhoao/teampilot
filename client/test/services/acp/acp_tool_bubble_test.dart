import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/acp/acp_tool_bubble.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';

void main() {
  const grok = GrokAcpToolCallMapper();
  const history = GrokAiHistoryCapability();
  final adapter = AcpToolBubbleAdapter.forAgent(mapper: grok, history: history);
  const command = 'cd /home/hhoa/git/hhoa/teampilot/client && dart test';

  test('without a mapper the call stays a generic title', () {
    final bubble = AcpToolBubbleAdapter.forAgent().adapt(
      name: 'execute',
      title: 'Run tests',
      args: const {'command': 'dart test'},
    );

    expect(bubble.toolName, 'Run tests');
    expect(bubble.category, AiToolCallCategory.other);
  });

  test('a stored command title is not guessed into a shell card', () {
    const stored =
        'cd /home/hhoa/git/hhoa/teampilot/client/packages/flutter_alacritty && cat .gitmodules';
    final bubble = AcpToolBubbleAdapter.forAgent().adapt(
      name: stored,
      title: stored,
    );

    expect(bubble.toolName, stored);
    expect(bubble.category, AiToolCallCategory.other);
  });

  test('Grok variant Bash, ReadFile, and SearchReplace become cards', () {
    final shell = adapter.adapt(
      name: 'Execute `$command`',
      title: 'Execute `$command`',
      args: const {
        'variant': 'Bash',
        'command': command,
        'description': 'Run tests',
        'is_background': false,
      },
    );
    final read = adapter.adapt(
      name: 'Read `/tmp/file.dart`',
      title: 'Read `/tmp/file.dart`',
      args: const {'variant': 'ReadFile', 'target_file': '/tmp/file.dart'},
    );
    final edit = adapter.adapt(
      name: 'Edit `/tmp/file.dart`',
      title: 'Edit `/tmp/file.dart`',
      args: const {
        'variant': 'SearchReplace',
        'file_path': '/tmp/file.dart',
        'old_string': '',
        'new_string': 'b',
      },
    );

    expect(shell.toolName, 'bash');
    expect(shell.category, AiToolCallCategory.command);
    expect(history.shellResolver.resolve(_part(shell))?.command, command);
    expect(read.toolName, 'read');
    expect(read.category, AiToolCallCategory.read);
    expect(history.fileResolver.resolve(_part(read))?.path, '/tmp/file.dart');
    expect(edit.toolName, 'edit');
    expect(edit.category, AiToolCallCategory.edit);
    expect(history.editResolver.resolve(_part(edit)), isNotNull);
  });

  test('Grok Updating plan becomes TodoWrite and Grep becomes grep', () {
    final todo = adapter.adapt(
      name: 'Updating plan',
      title: 'Updating plan',
      args: const {
        'variant': 'TodoWrite',
        'merge': true,
        'todos': [
          {'content': 'Task 9', 'status': 'pending'},
        ],
      },
    );
    final grep = adapter.adapt(
      name: 'enum HookEvent',
      title: 'enum HookEvent',
      args: const {'variant': 'Grep', 'pattern': 'enum HookEvent'},
    );

    expect(todo.toolName, 'TodoWrite');
    expect(todo.category, AiToolCallCategory.task);
    final liveGrep = adapter.adapt(
      name: 'search',
      title: 'enum HookEvent',
      args: const {'variant': 'Grep', 'pattern': 'enum HookEvent'},
    );

    expect(grep.toolName, 'grep');
    expect(grep.category, AiToolCallCategory.read);
    expect(liveGrep.toolName, 'grep');
    expect(liveGrep.category, AiToolCallCategory.read);
  });

  test('refine keeps a TodoWrite card that has no variant', () {
    final original = [
      AiMessage(
        id: 'a',
        role: AiRole.assistant,
        parts: [
          AiToolCallPart(
            toolCallId: 'todo',
            toolName: 'TodoWrite',
            category: AiToolCallCategory.task,
            args: const {
              'merge': true,
              'todos': [
                {'content': 'Task 9', 'status': 'pending'},
              ],
            },
          ),
        ],
      ),
    ];

    expect(identical(adapter.refineMessages(original), original), isTrue);
  });

  test('plain tool input is kept as input and JSON objects pass through', () {
    expect(acpToolArgsFromInput(name: 'execute', inputText: 'dart test'), {
      'input': 'dart test',
    });
    expect(
      acpToolArgsFromInput(name: 'execute', inputText: '{"command":"pwd"}'),
      {'command': 'pwd'},
    );
  });
}

AiToolCallPart _part(AcpToolBubble bubble) => AiToolCallPart(
  toolCallId: 't',
  toolName: bubble.toolName,
  args: bubble.args,
  category: bubble.category,
);
