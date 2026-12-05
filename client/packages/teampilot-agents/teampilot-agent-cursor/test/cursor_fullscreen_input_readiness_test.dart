import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';

void main() {
  test('Cursor startup flicker restarts dwell until the probe is stable', () {
    var now = DateTime(2026, 8, 28, 16);
    final watch = FullscreenInputSurfaceWatch(now: () => now);
    final readiness = const CursorTerminalBehavior().inputReadiness;

    expect(
      watch.observe(readiness: readiness, probeWindow: '→ Plan, search'),
      isFalse,
    );

    now = now.add(const Duration(milliseconds: 400));
    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'thinking\n→ Plan, search',
      ),
      isFalse,
      reason: 'full-screen redraws must restart dwell even if → is visible',
    );

    const settled = 'thinking\n→ Plan, search';
    now = now.add(const Duration(milliseconds: 999));
    expect(watch.observe(readiness: readiness, probeWindow: settled), isFalse);
    now = now.add(const Duration(milliseconds: 1));
    expect(watch.observe(readiness: readiness, probeWindow: settled), isTrue);
  });
}
