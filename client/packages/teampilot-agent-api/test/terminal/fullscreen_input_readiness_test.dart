import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('boot-frame-only surfaces are ready without a dwell', () {
    final watch = FullscreenInputSurfaceWatch();
    expect(
      watch.observe(
        readiness: FullscreenInputReadiness.bootFrameOnly,
        probeWindow: '',
      ),
      isTrue,
    );
  });
}
