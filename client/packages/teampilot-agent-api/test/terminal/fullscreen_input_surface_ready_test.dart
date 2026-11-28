import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('isTerminalInputSurfaceReady treats missing readiness as boot-only', () {
    expect(
      isTerminalInputSurfaceReady(readiness: null, probeWindow: ''),
      isTrue,
    );
  });
}
