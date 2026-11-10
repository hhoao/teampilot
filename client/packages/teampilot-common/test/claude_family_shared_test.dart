import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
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
