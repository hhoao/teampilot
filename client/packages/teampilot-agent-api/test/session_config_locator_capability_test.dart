import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('member path codec preserves the historical path encoding', () {
    expect(MemberPathCodec.safeSegment('Dev One'), 'dev-one');
    expect(MemberPathCodec.safeSegment('***'), '---');
    expect(MemberPathCodec.safeSegment(''), 'default');
  });

  test('default locator scopes mixed members and shares native dirs', () {
    const locator = DefaultCliConfigLayout();
    expect(
      locator.sessionMemberPathSegment(
        teamMode: TeamMode.mixed,
        memberId: 'Dev One',
      ),
      'dev-one',
    );
    expect(
      locator.sessionMemberPathSegment(
        teamMode: TeamMode.native,
        memberId: 'Dev One',
      ),
      isNull,
    );
  });

  test('locator can declare a CLI-specific mixed layout', () {
    const locator = _Locator();
    expect(
      locator.sessionMemberPathSegment(
        teamMode: TeamMode.mixed,
        memberId: 'dev',
      ),
      'custom-dev',
    );
  });

  test('environment lookup follows capability key priority', () {
    const locator = _Locator();
    expect(
      locator.configDirFromEnvironment({
        'SECONDARY': '/secondary',
        'PRIMARY': ' /primary ',
      }),
      '/primary',
    );
    expect(
      locator.configDirFromEnvironment({'SECONDARY': '/secondary'}),
      '/secondary',
    );
    expect(locator.configDirFromEnvironment(const {}), isNull);
  });
}

final class _Locator implements SessionConfigLocatorCapability {
  const _Locator();

  @override
  List<String> get configDirEnvKeys => const ['PRIMARY', 'SECONDARY'];

  @override
  String? sessionMemberPathSegment({
    required TeamMode teamMode,
    required String memberId,
  }) => teamMode == TeamMode.mixed ? 'custom-$memberId' : null;

  @override
  String sessionConfigDir(
    RuntimeLayout layout,
    AgentId tool, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  }) => '/config';
}
