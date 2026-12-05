import 'package:acpd/acpd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';

void main() {
  test('Cursor preserves private subagent session updates', () {
    const cursor = CursorAcpTranslator();
    const spawned = {
      'sessionUpdate': 'subagent_spawned',
      'subagentSessionId': 'child-1',
      '_meta': {
        'cursor': {'toolCallId': 'task-1'},
      },
    };
    expect(cursor.translatePrivateSessionUpdate(spawned), same(spawned));
    expect(
      cursor.translatePrivateSessionUpdate({
        'sessionUpdate': 'subagent_spawned',
        'subagentSessionId': '',
      }),
      isNull,
    );
    expect(
      cursor.translatePrivateSessionUpdate({
        'sessionUpdate': 'agent_message_chunk',
      }),
      isNull,
    );
  });

  test('Cursor shares the nested outcome envelope', () {
    const cursor = CursorAcpTranslator();
    expect(
      cursor.encodePermissionResponse(
        const PermissionSelected(optionId: 'allow-once'),
      ),
      {
        'outcome': {'outcome': 'selected', 'optionId': 'allow-once'},
      },
    );
    expect(cursor.encodePermissionResponse(const PermissionCancelled()), {
      'outcome': {'outcome': 'cancelled'},
    });
  });
}
