import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';

void main() {
  test('Cursor waits for its composer arrow', () {
    final cursor = CursorTerminalBehavior();
    expect(cursor.inputReadiness.waitsForSurface, isTrue);
    expect(cursor.inputReadiness.isReady('thinking'), isFalse);
    expect(cursor.inputReadiness.isReady('→ Plan, search'), isTrue);
  });

  test('Cursor composer chrome must dwell on a stable probe before submit', () {
    expect(
      const CursorTerminalBehavior().inputReadiness.readyDwell,
      const Duration(seconds: 1),
    );
  });

  test('Cursor allows 45s for cold plugin and catalog startup', () {
    expect(
      const CursorTerminalBehavior().startupDeadline,
      const Duration(seconds: 45),
    );
  });
}
