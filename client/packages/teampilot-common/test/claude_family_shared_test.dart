import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('drops agent-injected user rows but keeps real turns', () {
    final messages = <AiMessage>[];
    var seq = 0;
    String nextId() => 'fallback-${seq++}';

    appendClaudeJsonlEvent(messages, {
      'type': 'user',
      'isMeta': true,
      'message': {
        'content': '<task-notification>\n<task-id>YBQLoF</task-id>\n'
            '</task-notification>',
      },
    }, fallbackId: nextId);
    appendClaudeJsonlEvent(messages, {
      'type': 'user',
      'isCompactSummary': true,
      'message': {
        'content': '<conversation_history_summary>\nSummary: earlier work',
      },
    }, fallbackId: nextId);
    appendClaudeJsonlEvent(messages, {
      'type': 'user',
      'message': {'content': 'real question'},
    }, fallbackId: nextId);
    appendClaudeJsonlEvent(messages, {
      'type': 'assistant',
      'message': {'content': 'answer'},
    }, fallbackId: nextId);

    expect(messages.map((message) => message.role), [
      AiRole.user,
      AiRole.assistant,
    ]);
    expect((messages.first.parts.single as AiTextPart).text, 'real question');
    expect((messages.last.parts.single as AiTextPart).text, 'answer');
  });

  test('GeneratedScript carries fileName/content and optional targetDirectory',
      () {
    const plain = GeneratedScript(fileName: 'a.sh', content: 'echo hi');
    expect(plain.fileName, 'a.sh');
    expect(plain.content, 'echo hi');
    expect(plain.targetDirectory, isNull);

    const targeted = GeneratedScript(
      fileName: 'b.sh',
      content: 'echo bye',
      targetDirectory: '/opt/hooks',
    );
    expect(targeted.targetDirectory, '/opt/hooks');
  });

  test('mergeHooksInto appends a new hook entry', () {
    final result = mergeHooksInto(
      <String, Object?>{},
      <String, Object?>{
        'hooks': {
          'PreToolUse': [
            {
              'matcher': 'Bash',
              'hooks': [
                {'type': 'command', 'command': 'notify'},
              ],
            },
          ],
        },
      },
    );
    final hooks = result['hooks'] as Map<String, Object?>;
    expect((hooks['PreToolUse'] as List).length, 1);
  });

  test('mergeHooksInto is idempotent on (matcher, command) and keeps absence',
      () {
    Map<String, Object?> section(String command) => <String, Object?>{
      'hooks': {
        'PreToolUse': [
          {
            'matcher': 'Bash',
            'hooks': [
              {'type': 'command', 'command': command},
            ],
          },
        ],
      },
    };
    final once = mergeHooksInto(<String, Object?>{}, section('notify'));
    final twice = mergeHooksInto(once, section('notify'));
    final hooks = twice['hooks'] as Map<String, Object?>;
    expect((hooks['PreToolUse'] as List).length, 1,
        reason: 'duplicate (matcher, command) must not be appended');

    final absent = mergeHooksInto(<String, Object?>{}, <String, Object?>{
      'hooks': <String, Object?>{},
    });
    expect(absent.containsKey('hooks'), isFalse,
        reason: 'empty merge into settings without hooks keeps the key absent');
  });
}
