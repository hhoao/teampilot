import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('TerminalBehaviorCapability is an AgentCapability', () {
    expect(_Terminal(), isA<AgentCapability>());
  });

  test('PathReferenceFormatter quotes only when needed', () {
    const formatter = PathReferenceFormatter();
    expect(
      formatter.format('/a/b.dart', PathQuoting.posixQuoteIfNeeded),
      '/a/b.dart',
    );
    expect(
      formatter.format('/a b/c.dart', PathQuoting.posixQuoteIfNeeded),
      "'/a b/c.dart'",
    );
    expect(formatter.format('/a b', PathQuoting.none), '/a b');
  });

  test('LaunchArgPhase keeps its declaration order', () {
    expect(LaunchArgPhase.values.first, LaunchArgPhase.command);
    expect(LaunchArgPhase.values.last, LaunchArgPhase.user);
  });

  test('CliHeadlessLaunchContext defaults to full access and no stdin', () {
    const context = CliHeadlessLaunchContext(
      prompt: 'p',
      model: 'm',
      effort: 'high',
      configDir: '/cfg',
    );
    expect(context.securityPolicy, LaunchSecurityPolicy.fullAccess);
    expect(context.promptViaStdin, isFalse);
  });
}

final class _Terminal implements TerminalBehaviorCapability {
  @override
  bool get supportsTurnInterrupt => true;
  @override
  TurnInterruptPlan get interruptPlan =>
      const TurnInterruptPlan(steps: ['\x03']);
  @override
  bool get usesFullScreenInput => true;
  @override
  Duration get fullScreenPasteSettleDelay => const Duration(milliseconds: 10);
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
      FullscreenCrAckStrategy.anchorCellClears;
  @override
  bool get mentionAutocompletePopup => true;
  @override
  FullscreenInputReadiness get inputReadiness =>
      FullscreenInputReadiness.bootFrameOnly;
  @override
  Duration get startupDeadline => const Duration(seconds: 15);
}
