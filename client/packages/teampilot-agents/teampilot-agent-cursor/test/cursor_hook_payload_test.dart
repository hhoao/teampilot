import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';

void main() {
  test('cursor pushes the bus protocol with a flat stdout payload', () {
    const cap = CursorHookWriter();
    expect(cap.pushesBusProtocol, isTrue);
    expect(
      jsonEncode(cap.sessionStartStdoutPayload(additionalContext: 'ctx')),
      '{"additional_context":"ctx"}',
    );
  });
}
