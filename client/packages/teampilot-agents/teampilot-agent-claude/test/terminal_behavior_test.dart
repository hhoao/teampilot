import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test('ClaudeTerminalBehavior exposes the claude PTY contract', () {
    const cap = ClaudeTerminalBehavior();
    expect(cap, isA<TerminalBehaviorCapability>());
    expect(cap.supportsTurnInterrupt, isTrue);
    expect(cap.interruptPlan.steps, ['\x03']);
    expect(cap.usesFullScreenInput, isTrue);
    expect(cap.fullScreenPasteSettleDelay, const Duration(milliseconds: 10));
    expect(cap.usesGridPasteAck, isTrue);
    expect(cap.usesHookSubmitAck, isTrue);
    expect(cap.usesPasteBaseline, isFalse);
    expect(cap.pasteZoneBottomPad, 0);
    expect(cap.mentionAutocompletePopup, isTrue);
    expect(
      cap.fullscreenCrAckStrategy,
      FullscreenCrAckStrategy.anchorCellClears,
    );
    expect(cap.inputReadiness, FullscreenInputReadiness.bootFrameOnly);
    expect(cap.startupDeadline, const Duration(seconds: 15));
    expect(cap.pathDropBehavior.mode, TerminalPathDropMode.bracketedNoSubmit);
    expect(cap.pathDropBehavior.quoting, PathQuoting.posixQuoteIfNeeded);
  });

  test('Claude does not wait for composer chrome beyond boot frame', () {
    expect(
      const ClaudeTerminalBehavior().inputReadiness.waitsForSurface,
      isFalse,
    );
  });
}
