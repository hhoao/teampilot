import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('MemberAgentPresetStyle enumerates both catalog styles', () {
    expect(MemberAgentPresetStyle.values, [
      MemberAgentPresetStyle.flashskyaiCatalog,
      MemberAgentPresetStyle.claudeAgentType,
    ]);
  });

  test('TeamBehaviorCapability is an AgentCapability', () {
    expect(_Impl(), isA<AgentCapability>());
  });

  test('TeamBehaviorCapability getters are part of the contract', () {
    final cap = _Impl();
    expect(cap.supportsNativeTeam, isTrue);
    expect(cap.doneEventNames, {'Stop'});
    expect(cap.agentPresetStyle, MemberAgentPresetStyle.claudeAgentType);
  });
}

final class _Impl implements TeamBehaviorCapability {
  @override
  bool get supportsNativeTeam => true;
  @override
  bool get longBlockingWaitForMessage => true;
  @override
  bool get supportsLocalStdioBridge => false;
  @override
  Set<String> get doneEventNames => const {'Stop'};
  @override
  bool get requiresPtyFallback => false;
  @override
  bool get usesDoorbellPush => false;
  @override
  bool get defaultForceWaitBeforeStop => false;
  @override
  bool get usesClaudeRoster => true;
  @override
  bool get usesShellActivity => false;
  @override
  MemberAgentPresetStyle? get agentPresetStyle =>
      MemberAgentPresetStyle.claudeAgentType;
}
