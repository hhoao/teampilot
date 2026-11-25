import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('boot-frame-only surfaces are ready without a dwell', () {
    final watch = TuiInputSurfaceWatch();
    expect(
      watch.observe(
        readiness: TuiInputReadiness.bootFrameOnly,
        probeWindow: '',
      ),
      isTrue,
    );
  });

  test('composer chrome is not submit-ready until dwell elapses', () {
    var now = DateTime(2026, 8, 19, 16);
    final watch = TuiInputSurfaceWatch(now: () => now);
    const readiness = TuiInputReadiness(
      readyNeedles: ['› '],
      readyDwell: Duration(seconds: 1),
    );

    expect(
      watch.observe(readiness: readiness, probeWindow: '› hello'),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 999));
    expect(
      watch.observe(readiness: readiness, probeWindow: '› hello'),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 1));
    expect(watch.observe(readiness: readiness, probeWindow: '› hello'), isTrue);
  });

  test('losing composer chrome restarts dwell', () {
    var now = DateTime(2026, 8, 19, 16);
    final watch = TuiInputSurfaceWatch(now: () => now);
    const readiness = TuiInputReadiness(
      readyNeedles: ['› '],
      readyDwell: Duration(seconds: 1),
    );

    watch.observe(readiness: readiness, probeWindow: '› hello');
    now = now.add(const Duration(milliseconds: 800));
    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'Do you trust this directory?',
      ),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 200));
    expect(
      watch.observe(readiness: readiness, probeWindow: '› hello'),
      isFalse,
      reason: 'dwell must restart after the composer disappears',
    );
    now = now.add(const Duration(seconds: 1));
    expect(watch.observe(readiness: readiness, probeWindow: '› hello'), isTrue);
  });

  test('history still painting restarts dwell and later replay unreadies', () {
    var now = DateTime(2026, 8, 27, 16);
    final watch = TuiInputSurfaceWatch(now: () => now);
    const readiness = TuiInputReadiness(
      readyNeedles: ['› '],
      readyDwell: Duration(seconds: 1),
    );
    const settled = 'assistant: ok\nuser: 提交吧\ngpt-5.6 default · /tmp\n› ';

    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'gpt-5.6 default · /tmp\n› ',
      ),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 800));
    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'user: 提交吧\ngpt-5.6 default · /tmp\n› ',
      ),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 800));
    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'assistant: ok\nuser: 提交吧\ngpt-5.6 default · /tmp\n› ',
      ),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 999));
    expect(watch.observe(readiness: readiness, probeWindow: settled), isFalse);
    now = now.add(const Duration(milliseconds: 1));
    expect(watch.observe(readiness: readiness, probeWindow: settled), isTrue);
    now = now.add(const Duration(milliseconds: 50));
    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'later history\n$settled',
      ),
      isFalse,
      reason: 'history starting after chrome was ready must unready',
    );
  });

  test('boot gate needles are detected independently of readiness', () {
    const readiness = TuiInputReadiness(
      readyNeedles: ['→ Plan, search'],
      bootGateNeedles: ['Do you trust this directory?'],
    );

    expect(readiness.isReady('→ Plan, search'), isTrue);
    expect(
      readiness.needsBootGateNudge('Do you trust this directory?'),
      isTrue,
    );
    expect(
      isTuiInputSurfaceReady(
        readiness: readiness,
        probeWindow: 'Do you trust this directory?',
      ),
      isFalse,
    );
  });
}
