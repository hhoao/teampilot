import 'package:acpd/acpd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';

void main() {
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
