import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test(
    'protocol config carries only protocol policy and production timing',
    () {
      const config = TuiProtocolConfig();

      expect(config.crAckConfig.strategy, TuiCrAckStrategy.anchorCellClears);
      expect(config.crAckConfig.hookSubmitAck, isFalse);
      expect(config.crAckConfig.pasteBaseline, isFalse);
      expect(config.crAckConfig.pasteZoneBottomPad, 0);
      expect(config.readiness, TuiInputReadiness.bootFrameOnly);
      expect(config.timing.afterClear, const Duration(milliseconds: 350));
      expect(config.timing.afterPaste, const Duration(milliseconds: 700));
      expect(config.timing.pollTimeout, const Duration(seconds: 8));
      expect(config.timing.stagingMaxAttempts, 90);
      expect(config.timing.crMaxAttempts, 4);
      expect(config.timing.sendAckTimeout, const Duration(seconds: 12));
      expect(config.timing.afterPasteAck, const Duration(milliseconds: 800));
      expect(
        config.timing.afterDismissPopup,
        const Duration(milliseconds: 150),
      );
      expect(config.pasteSettle, Duration.zero);
      expect(config.interruptPlan.steps, ['\x03']);
      expect(config.dismissMentionPopup, isFalse);
      expect(config.bootQuietAfter, const Duration(milliseconds: 500));
      expect(config.bootMaxWait, const Duration(seconds: 8));
      expect(config.idleAfter, const Duration(milliseconds: 2500));
      expect(config.readinessPollInterval, const Duration(milliseconds: 100));
    },
  );

  test('controlled timing keeps retries bounded without production sleeps', () {
    final timing = TuiAutomationTiming.controlled();

    expect(timing.afterClear, Duration.zero);
    expect(timing.afterPaste, Duration.zero);
    expect(timing.crMaxAttempts, 2);
    expect(timing.stagingMaxAttempts, 2);
    expect(timing.pollTimeout, const Duration(milliseconds: 20));
    expect(timing.pollInterval, const Duration(milliseconds: 1));
    expect(timing.sendAckTimeout, const Duration(milliseconds: 500));
  });

  test('scripted surface feeds syncs paints and exposes a pure grid', () async {
    final surface = ScriptedTuiSurface.fromRows(['ready'], cursorRow: 0);
    final painted = surface.painted(timeout: const Duration(seconds: 1));

    surface.feed([0x1b, 0x5b, 0x32, 0x4a]);
    await surface.sync();
    surface.paint();
    await painted;

    expect(surface.fed, [
      [0x1b, 0x5b, 0x32, 0x4a],
    ]);
    expect(surface.syncCalls, 1);
    expect(surface.grid.rows, 1);
    expect(surface.grid.codepointAt(0, 0), 'r'.codeUnitAt(0));
  });

  test('controlled protocol events stay typed', () async {
    final events = ControlledTuiProtocolEvents();
    final next = events.stream.first;

    events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));

    expect(await next, isA<TuiHookAcknowledged>());
    await events.close();
  });
}
