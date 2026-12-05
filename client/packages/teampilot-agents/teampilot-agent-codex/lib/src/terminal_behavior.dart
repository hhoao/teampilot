import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class CodexTerminalBehavior
    implements TerminalBehaviorCapability, PackageTuiExecutionCapability {
  const CodexTerminalBehavior();
  @override
  bool get supportsTurnInterrupt => true;
  @override
  TurnInterruptPlan get interruptPlan =>
      const TurnInterruptPlan(steps: ['\x03']);
  @override
  bool get usesFullScreenInput => true;
  @override
  Duration get fullScreenPasteSettleDelay => const Duration(milliseconds: 150);
  @override
  bool get usesGridPasteAck => true;
  @override
  bool get usesHookSubmitAck => true;
  @override
  bool get usesPasteBaseline => false;
  @override
  int get pasteZoneBottomPad => 0;

  @override
  TerminalPathDropBehavior get pathDropBehavior =>
      TerminalPathDropBehavior.defaultFor(usesFullScreenInput: true);
  @override
  FullscreenCrAckStrategy get fullscreenCrAckStrategy =>
      FullscreenCrAckStrategy.composerMovesDown;
  @override
  bool get mentionAutocompletePopup => false;

  @override
  FullscreenInputReadiness get inputReadiness => const FullscreenInputReadiness(
    readyNeedles: ['default \u00b7', '\u203a'],
    bootGateNeedles: [
      'Press enter',
      'trust',
      'Yes, continue',
      'Sign in with ChatGPT',
    ],
    // Quiet window after chrome AND probe contents stop changing. Resume
    // paints › / default · immediately, then streams history; CR during
    // that replay is swallowed or stacked (double-send / stuck composer).
    readyDwell: Duration(seconds: 1),
  );
  @override
  Duration get startupDeadline => const Duration(seconds: 15);
}
