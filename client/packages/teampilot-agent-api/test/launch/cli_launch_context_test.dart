import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  const nativeTeam = TeamProfile(
    id: 'team',
    name: ' Native Team ',
    teamMode: TeamMode.native,
  );
  const mixedTeam = TeamProfile(
    id: 'mixed',
    name: 'Mixed Team',
    teamMode: TeamMode.mixed,
  );
  const member = TeamMemberConfig(id: ' member-id ', name: 'Member');

  test('copyWith replaces selected launch fields and preserves the rest', () {
    const context = CliLaunchContext(
      team: nativeTeam,
      member: member,
      sessionTeam: 'session-team',
      workingDirectory: r'C:\work',
      additionalDirectories: [r'C:\extra'],
      fixedSessionId: 'fixed',
      resumeSessionId: 'resume',
      settingsPath: '/settings.json',
      appendSystemPromptFile: '/prompt.txt',
      dialect: PathDialect.wsl,
      nativeAgentTeam: false,
    );

    final copied = context.copyWith(
      workingDirectory: '/workspace',
      additionalDirectories: const ['/shared'],
      resumeSessionId: null,
    );

    expect(copied.team, same(nativeTeam));
    expect(copied.member, same(member));
    expect(copied.sessionTeam, 'session-team');
    expect(copied.workingDirectory, '/workspace');
    expect(copied.additionalDirectories, ['/shared']);
    expect(copied.fixedSessionId, 'fixed');
    expect(copied.resumeSessionId, 'resume');
    expect(copied.settingsPath, '/settings.json');
    expect(copied.appendSystemPromptFile, '/prompt.txt');
    expect(copied.dialect, PathDialect.wsl);
    expect(copied.nativeAgentTeam, isFalse);
  });

  test('defaults and copies the resolved launch security policy', () {
    const context = CliLaunchContext(team: nativeTeam, member: member);
    expect(context.launchSecurityPolicy, LaunchSecurityPolicy.fullAccess);

    const intermediateMember = TeamMemberConfig(
      id: 'member-id',
      name: 'Member',
    );
    expect(
      const CliLaunchContext(
        team: nativeTeam,
        member: intermediateMember,
      ).launchSecurityPolicy,
      LaunchSecurityPolicy.fullAccess,
    );

    const fullAccess = LaunchSecurityPolicy.fullAccess;
    expect(
      context.copyWith(launchSecurityPolicy: fullAccess).launchSecurityPolicy,
      fullAccess,
    );
  });

  test(
    'teamName prefers the session team and trims the fallback team name',
    () {
      expect(
        const CliLaunchContext(team: nativeTeam, member: member).teamName,
        'Native Team',
      );
      expect(
        const CliLaunchContext(
          team: nativeTeam,
          member: member,
          sessionTeam: ' runtime-team ',
        ).teamName,
        ' runtime-team ',
      );
    },
  );

  test('memberCliId returns the trimmed roster id', () {
    expect(
      const CliLaunchContext(team: nativeTeam, member: member).memberCliId,
      'member-id',
    );
  });

  test('memberDisplayName returns the trimmed display name', () {
    expect(
      const CliLaunchContext(
        team: nativeTeam,
        member: TeamMemberConfig(id: 'member-id', name: ' Display Name '),
      ).memberDisplayName,
      'Display Name',
    );
  });

  test('usesNativeAgentTeam derives from team mode and honors an override', () {
    expect(
      const CliLaunchContext(
        team: nativeTeam,
        member: member,
      ).usesNativeAgentTeam,
      isTrue,
    );
    expect(
      const CliLaunchContext(
        team: mixedTeam,
        member: member,
      ).usesNativeAgentTeam,
      isFalse,
    );
    expect(
      const CliLaunchContext(
        team: mixedTeam,
        member: member,
        nativeAgentTeam: true,
      ).usesNativeAgentTeam,
      isTrue,
    );
  });

  group('spellPathForProcess', () {
    test('Git Bash (msys) gets /c for a Windows-addressed path', () {
      expect(
        spellPathForProcess(
          r'C:\Users\alice\repo',
          addressing: PathAddressing.windows,
          dialect: PathDialect.msys,
        ),
        '/c/Users/alice/repo',
      );
    });

    test('WSL gets /mnt for a Windows-addressed path', () {
      expect(
        spellPathForProcess(
          r'C:\Users\alice\repo',
          addressing: PathAddressing.windows,
          dialect: PathDialect.wsl,
        ),
        '/mnt/c/Users/alice/repo',
      );
      expect(
        spellPathForProcess(
          r'\\wsl$\Ubuntu\home\alice',
          addressing: PathAddressing.windows,
          dialect: PathDialect.wsl,
        ),
        '/home/alice',
      );
    });

    test('a native Windows process keeps the Windows spelling', () {
      expect(
        spellPathForProcess(
          r'C:\Users\alice\repo',
          addressing: PathAddressing.windows,
          dialect: PathDialect.windows,
        ),
        r'C:\Users\alice\repo',
      );
    });

    test('a POSIX process keeps a POSIX-addressed path unchanged', () {
      expect(
        spellPathForProcess(
          '/home/alice/repo',
          addressing: PathAddressing.posix,
          dialect: PathDialect.posix,
        ),
        '/home/alice/repo',
      );
    });

    test('a spelling the dialect cannot express throws', () {
      expect(
        () => spellPathForProcess(
          'relative/repo',
          addressing: PathAddressing.windows,
          dialect: PathDialect.wsl,
        ),
        throwsArgumentError,
      );
      expect(
        () => spellPathForProcess(
          '/home/alice/repo',
          addressing: PathAddressing.posix,
          dialect: PathDialect.wsl,
        ),
        throwsArgumentError,
      );
    });
  });
}
