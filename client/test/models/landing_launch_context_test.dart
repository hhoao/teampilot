import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/landing_launch_context.dart';

void main() {
  test('copyWith can clear presetId and set custom cli', () {
    const base = LandingLaunchContext(isPersonal: true, presetId: 'p1');
    final next = base.copyWith(
      presetId: null,
      cli: const AgentId('cursor'),
      provider: 'cursor-account',
    );
    expect(next.presetId, isNull);
    expect(next.cli, const AgentId('cursor'));
    expect(next.provider, 'cursor-account');
  });

  test('personal context always clears generate launch', () {
    const draft = LandingLaunchContext(isPersonal: true, generateLaunch: true);
    expect(draft.generateLaunch, isFalse);
    expect(
      draft.copyWith(isPersonal: false, generateLaunch: true).generateLaunch,
      isTrue,
    );
    expect(draft.copyWith(isPersonal: true).generateLaunch, isFalse);
  });

  test('autoCreateWorktree defaults false and copyWith preserves it', () {
    const draft = LandingLaunchContext(isPersonal: true);
    expect(draft.autoCreateWorktree, isFalse);
    final armed = draft.copyWith(autoCreateWorktree: true);
    expect(armed.autoCreateWorktree, isTrue);
    expect(armed.copyWith().autoCreateWorktree, isTrue);
    expect(
      armed.copyWith(autoCreateWorktree: false).autoCreateWorktree,
      isFalse,
    );
  });
}
