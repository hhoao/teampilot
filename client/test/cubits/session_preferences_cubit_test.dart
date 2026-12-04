import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/models/cli_binary_kind.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/models/session_preferences.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  // Windows validates that a configured path is spawnable (a native extension
  // and an existing file), so the precedence tests use real temp executables
  // instead of POSIX-looking strings.
  late Directory spawnDir;
  setUp(() {
    spawnDir = Directory.systemTemp.createTempSync('tp_session_prefs_');
  });
  tearDown(() {
    if (spawnDir.existsSync()) spawnDir.deleteSync(recursive: true);
  });

  String executableNamed(String name) {
    final file = File(
      p.join(spawnDir.path, Platform.isWindows ? '$name.cmd' : name),
    );
    file.writeAsStringSync('');
    return file.path;
  }

  Future<SessionPreferencesCubit> makeCubit({
    Map<AgentId, String> locatedExecutables = const {},
    Map<AgentId, String> locatedAcpAdapters = const {},
    Map<String, String> locatedToolchains = const {},
  }) async {
    final prefs = await SharedPreferences.getInstance();
    return SessionPreferencesCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: SessionPreferencesRepository(prefs),
      locatedExecutables: locatedExecutables,
      locatedAcpAdapters: locatedAcpAdapters,
      locatedToolchains: locatedToolchains,
    );
  }

  test('local discovery starts incomplete and completes once', () async {
    final cubit = await makeCubit();
    expect(cubit.localDiscoveryCompleted, isFalse);

    final revision = cubit.state.locatedExecutablesRevision;
    cubit.markLocalDiscoveryCompleted();
    expect(cubit.localDiscoveryCompleted, isTrue);
    expect(cubit.state.locatedExecutablesRevision, revision + 1);

    cubit.markLocalDiscoveryCompleted();
    expect(cubit.state.locatedExecutablesRevision, revision + 1);
  });

  test('resolveExecutable prefers user path over located path', () async {
    final located = executableNamed('flashskyai-located');
    final user = executableNamed('flashskyai-user');
    final cubit = await makeCubit(
      locatedExecutables: {const AgentId('flashskyai'): located},
    );
    await cubit.load();
    await cubit.setCliExecutablePathFor(const AgentId('flashskyai'), user);

    expect(cubit.resolveExecutable(const AgentId('flashskyai')), user);
  });

  test(
    'resolveExecutable falls back to located path when user path empty',
    () async {
      final located = executableNamed('flashskyai');
      final cubit = await makeCubit(
        locatedExecutables: {const AgentId('flashskyai'): located},
      );
      await cubit.load();

      expect(cubit.resolveExecutable(const AgentId('flashskyai')), located);
    },
  );

  test(
    'resolveExecutable falls back to bare flashskyai when nothing known',
    () async {
      final cubit = await makeCubit();
      await cubit.load();

      expect(
        cubit.resolveExecutable(const AgentId('flashskyai')),
        'flashskyai',
      );
    },
  );

  test(
    'setCliExecutablePathFor flashskyai persists and emits new state',
    () async {
      final cubit = await makeCubit();
      await cubit.load();
      await cubit.setCliExecutablePathFor(
        const AgentId('flashskyai'),
        '/a/b/flashskyai',
      );

      expect(
        cubit.state.preferences.cliExecutablePathFor('flashskyai'),
        '/a/b/flashskyai',
      );

      final cubit2 = await makeCubit();
      await cubit2.load();
      expect(
        cubit2.state.preferences.cliExecutablePathFor('flashskyai'),
        '/a/b/flashskyai',
      );
    },
  );

  test('setAutoLaunchAllMembersOnConnect persists the flag', () async {
    final cubit = await makeCubit();
    await cubit.load();
    await cubit.setAutoLaunchAllMembersOnConnect(true);

    expect(cubit.state.preferences.autoLaunchAllMembersOnConnect, true);
  });

  test('setClaudePersonalAcpDefault persists the flag', () async {
    final cubit = await makeCubit();
    await cubit.load();
    expect(
      cubit.state.preferences.acpDefaultFor(const AgentId('claude')),
      true,
    );

    await cubit.setAcpDefaultFor(const AgentId('claude'), false);
    expect(
      cubit.state.preferences.acpDefaultFor(const AgentId('claude')),
      false,
    );

    final cubit2 = await makeCubit();
    await cubit2.load();
    expect(
      cubit2.state.preferences.acpDefaultFor(const AgentId('claude')),
      false,
    );
  });

  test('setCursorPersonalAcpDefault persists the flag', () async {
    final cubit = await makeCubit();
    await cubit.load();
    expect(
      cubit.state.preferences.acpDefaultFor(const AgentId('cursor')),
      true,
    );

    await cubit.setAcpDefaultFor(const AgentId('cursor'), false);
    expect(
      cubit.state.preferences.acpDefaultFor(const AgentId('cursor')),
      false,
    );

    final cubit2 = await makeCubit();
    await cubit2.load();
    expect(
      cubit2.state.preferences.acpDefaultFor(const AgentId('cursor')),
      false,
    );
  });

  test('setOpencodePersonalAcpDefault persists the flag', () async {
    final cubit = await makeCubit();
    await cubit.load();
    expect(
      cubit.state.preferences.acpDefaultFor(const AgentId('opencode')),
      true,
    );

    await cubit.setAcpDefaultFor(const AgentId('opencode'), false);
    expect(
      cubit.state.preferences.acpDefaultFor(const AgentId('opencode')),
      false,
    );

    final cubit2 = await makeCubit();
    await cubit2.load();
    expect(
      cubit2.state.preferences.acpDefaultFor(const AgentId('opencode')),
      false,
    );
  });

  test('setCodexPersonalAcpDefault persists the flag', () async {
    final cubit = await makeCubit();
    await cubit.load();
    expect(cubit.state.preferences.acpDefaultFor(const AgentId('codex')), true);

    await cubit.setAcpDefaultFor(const AgentId('codex'), false);
    expect(
      cubit.state.preferences.acpDefaultFor(const AgentId('codex')),
      false,
    );

    final cubit2 = await makeCubit();
    await cubit2.load();
    expect(
      cubit2.state.preferences.acpDefaultFor(const AgentId('codex')),
      false,
    );
    expect(
      cubit2.state.preferences.acpDefaultFor(const AgentId('claude')),
      true,
    );
  });

  test('setAcpPermissionDefault persists ask', () async {
    final cubit = await makeCubit();
    await cubit.load();
    expect(
      cubit.state.preferences.acpPermissionDefault,
      LaunchSecurityPolicy.fullAccess,
    );
    await cubit.setAcpPermissionDefault(LaunchSecurityPolicy.ask);
    expect(
      cubit.state.preferences.acpPermissionDefault,
      LaunchSecurityPolicy.ask,
    );
    final cubit2 = await makeCubit();
    await cubit2.load();
    expect(
      cubit2.state.preferences.acpPermissionDefault,
      LaunchSecurityPolicy.ask,
    );
  });

  test('setReclaimIdleTerminals persists the flag', () async {
    final cubit = await makeCubit();
    await cubit.load();
    await cubit.setReclaimIdleTerminals(false);

    expect(cubit.state.preferences.reclaimIdleTerminals, false);

    final cubit2 = await makeCubit();
    await cubit2.load();
    expect(cubit2.state.preferences.reclaimIdleTerminals, false);
  });

  test('setReclaimIdleTerminalAfterMinutes stores seconds', () async {
    final cubit = await makeCubit();
    await cubit.load();
    await cubit.setReclaimIdleTerminalAfterMinutes(2);

    expect(cubit.state.preferences.reclaimIdleTerminalAfterSeconds, 120);
  });

  test('setScopeSessionsToSelectedTeam persists the flag', () async {
    final cubit = await makeCubit();
    await cubit.load();
    await cubit.setScopeSessionsToSelectedTeam(true);

    expect(cubit.state.preferences.scopeSessionsToSelectedTeam, true);

    final cubit2 = await makeCubit();
    await cubit2.load();
    expect(cubit2.state.preferences.scopeSessionsToSelectedTeam, true);
  });

  test(
    'terminalLinkClickOpensInApp defaults to true and persists toggle',
    () async {
      final cubit = await makeCubit();
      await cubit.load();
      expect(cubit.state.preferences.terminalLinkClickOpensInApp, true);

      await cubit.setTerminalLinkClickOpensInApp(false);
      expect(cubit.state.preferences.terminalLinkClickOpensInApp, false);

      final cubit2 = await makeCubit();
      await cubit2.load();
      expect(cubit2.state.preferences.terminalLinkClickOpensInApp, false);
    },
  );

  test('notifyOnSessionIdle defaults to true and persists toggle', () async {
    final cubit = await makeCubit();
    await cubit.load();
    expect(cubit.state.preferences.notifyOnSessionIdle, true);

    await cubit.setNotifyOnSessionIdle(false);
    expect(cubit.state.preferences.notifyOnSessionIdle, false);

    final cubit2 = await makeCubit();
    await cubit2.load();
    expect(cubit2.state.preferences.notifyOnSessionIdle, false);
  });

  test(
    'setDefaultSshWorkingDirectory persists the remote default cwd',
    () async {
      final cubit = await makeCubit();
      await cubit.load();
      await cubit.setDefaultSshWorkingDirectory(' ~/work ');

      expect(cubit.state.preferences.defaultSshWorkingDirectory, '~/work');

      final cubit2 = await makeCubit();
      await cubit2.load();
      expect(cubit2.state.preferences.defaultSshWorkingDirectory, '~/work');
    },
  );

  test('setSshUseLoginShell persists the shell launch flag', () async {
    final cubit = await makeCubit();
    await cubit.load();
    await cubit.setSshUseLoginShell(true);

    expect(cubit.state.preferences.sshUseLoginShell, true);
  });

  test(
    'setCliExecutablePathFor flashskyai trims whitespace and treats blank as cleared',
    () async {
      final located = executableNamed('flashskyai');
      final cubit = await makeCubit(
        locatedExecutables: {const AgentId('flashskyai'): located},
      );
      await cubit.load();
      await cubit.setCliExecutablePathFor(const AgentId('flashskyai'), '   ');

      expect(cubit.state.preferences.cliExecutablePathFor('flashskyai'), '');
      expect(cubit.resolveExecutable(const AgentId('flashskyai')), located);
    },
  );

  test(
    'resolveExecutable resolves non-flashskyai tools independently',
    () async {
      final flashskyai = executableNamed('flashskyai');
      final claude = executableNamed('claude');
      final cubit = await makeCubit(
        locatedExecutables: {
          const AgentId('flashskyai'): flashskyai,
          const AgentId('claude'): claude,
        },
      );
      await cubit.load();

      expect(cubit.resolveExecutable(const AgentId('flashskyai')), flashskyai);
      expect(cubit.resolveExecutable(const AgentId('claude')), claude);
      expect(cubit.resolveExecutable(const AgentId('codex')), 'codex');
    },
  );

  test('setCliExecutablePathFor persists tool-specific paths', () async {
    final user = executableNamed('claude');
    final cubit = await makeCubit(
      locatedExecutables: {
        const AgentId('claude'): executableNamed('claude-located'),
      },
    );
    await cubit.load();
    await cubit.setCliExecutablePathFor(const AgentId('claude'), ' $user ');

    expect(cubit.state.preferences.cliExecutablePaths, {'claude': user});
    expect(cubit.resolveExecutable(const AgentId('claude')), user);

    final cubit2 = await makeCubit();
    await cubit2.load();
    expect(cubit2.state.preferences.cliExecutablePaths, {'claude': user});
  });

  test('setCliExecutablePathFor clears blank non-flashskyai paths', () async {
    final located = executableNamed('claude-located');
    final cubit = await makeCubit(
      locatedExecutables: {const AgentId('claude'): located},
    );
    await cubit.load();
    await cubit.setCliExecutablePathFor(
      const AgentId('claude'),
      executableNamed('claude-user'),
    );
    await cubit.setCliExecutablePathFor(const AgentId('claude'), '   ');

    expect(cubit.state.preferences.cliExecutablePaths, isEmpty);
    expect(cubit.resolveExecutable(const AgentId('claude')), located);
  });

  test('mergeLocatedExecutables bumps revision when paths change', () async {
    final cubit = await makeCubit();
    await cubit.load();
    expect(cubit.state.locatedExecutablesRevision, 0);

    cubit.mergeLocatedExecutables({
      const AgentId('claude'): '/usr/local/bin/claude',
    });
    expect(cubit.state.locatedExecutablesRevision, 1);
    expect(cubit.hasKnownCliExecutable(const AgentId('claude')), isTrue);

    cubit.mergeLocatedExecutables({
      const AgentId('claude'): '/usr/local/bin/claude',
    });
    expect(cubit.state.locatedExecutablesRevision, 1);
  });

  test('hasKnownCliExecutable is false for bare PATH fallback', () async {
    final cubit = await makeCubit();
    await cubit.load();

    expect(cubit.hasKnownCliExecutable(const AgentId('claude')), isFalse);
    expect(cubit.resolveExecutable(const AgentId('claude')), 'claude');
  });

  test('hasKnownCliExecutable is true for configured path', () async {
    final cubit = await makeCubit();
    await cubit.load();
    await cubit.setCliExecutablePathFor(const AgentId('claude'), '/opt/claude');

    expect(cubit.hasKnownCliExecutable(const AgentId('claude')), isTrue);
  });

  test('mergeLocatedToolchains bumps revision and resolves path', () async {
    final cubit = await makeCubit();
    await cubit.load();

    cubit.mergeLocatedToolchains(const {
      SessionPreferences.toolchainGit: '/usr/bin/git',
      SessionPreferences.toolchainNode: '/usr/bin/node',
    });

    expect(cubit.state.locatedExecutablesRevision, 1);
    expect(
      cubit.hasKnownToolchainExecutable(SessionPreferences.toolchainGit, 'git'),
      isTrue,
    );
    expect(
      cubit.resolveToolchainExecutable(SessionPreferences.toolchainGit, 'git'),
      '/usr/bin/git',
    );
  });

  test(
    'hasKnownToolchainExecutable is true for bare discovered git name',
    () async {
      final cubit = await makeCubit(
        locatedToolchains: const {SessionPreferences.toolchainGit: 'git'},
      );
      await cubit.load();

      expect(
        cubit.hasKnownToolchainExecutable(
          SessionPreferences.toolchainGit,
          'git',
        ),
        isTrue,
      );
    },
  );

  test(
    'mergeLocatedAcpAdapters bumps revision and ignores bare names',
    () async {
      final cubit = await makeCubit();
      await cubit.load();
      cubit.mergeLocatedAcpAdapters({
        const AgentId('claude'): '/opt/claude-agent-acp',
        const AgentId('codex'): 'codex-acp',
      });
      expect(
        cubit.discoveredAcpAdapterPath(const AgentId('claude')),
        '/opt/claude-agent-acp',
      );
      expect(cubit.hasKnownAcpAdapter(const AgentId('claude')), isTrue);
      expect(cubit.hasKnownAcpAdapter(const AgentId('codex')), isFalse);
      final rev = cubit.state.locatedExecutablesRevision;
      cubit.mergeLocatedAcpAdapters({
        const AgentId('claude'): '/opt/claude-agent-acp',
      });
      expect(cubit.state.locatedExecutablesRevision, rev);
    },
  );

  test('setAcpAdapterPathFor persists and beats discovery', () async {
    final cubit = await makeCubit();
    await cubit.load();
    cubit.mergeLocatedAcpAdapters({
      const AgentId('claude'): '/discovered/claude-agent-acp',
    });
    await cubit.setAcpAdapterPathFor(
      const AgentId('claude'),
      '/opt/claude-agent-acp',
    );
    expect(
      cubit.configuredAcpAdapterPath(const AgentId('claude')),
      '/opt/claude-agent-acp',
    );
    expect(
      cubit.resolveAcpAdapterPath(const AgentId('claude')),
      '/opt/claude-agent-acp',
    );
    expect(cubit.hasKnownAcpAdapter(const AgentId('claude')), isTrue);

    cubit.mergeLocatedAcpAdapters({
      const AgentId('claude'): '/other/claude-agent-acp',
    });
    expect(
      cubit.resolveAcpAdapterPath(const AgentId('claude')),
      '/opt/claude-agent-acp',
    );
    expect(
      cubit.state.preferences.acpAdapterPaths['claude'],
      '/opt/claude-agent-acp',
    );
  });

  test(
    'resolveAcpAdapterPath falls back to discovery when stored empty',
    () async {
      final cubit = SessionPreferencesCubit(
        cliToolRegistry: AgentCatalog.instance,
        repository: SessionPreferencesRepository(
          await SharedPreferences.getInstance(),
        ),
        locatedAcpAdapters: {
          const AgentId('claude'): '/usr/bin/claude-agent-acp',
        },
      );
      await cubit.load();
      expect(cubit.configuredAcpAdapterPath(const AgentId('claude')), '');
      expect(
        cubit.resolveAcpAdapterPath(const AgentId('claude')),
        '/usr/bin/claude-agent-acp',
      );
    },
  );

  test('mergeBinaryVersion stores installed and latest per kind', () async {
    final cubit = await makeCubit();
    await cubit.load();
    cubit.mergeBinaryVersion(
      cli: const AgentId('claude'),
      kind: CliBinaryKind.cli,
      installed: '2.1.4',
      latest: '2.2.0',
    );
    expect(
      cubit.installedVersion(const AgentId('claude'), CliBinaryKind.cli),
      '2.1.4',
    );
    expect(
      cubit.latestVersion(const AgentId('claude'), CliBinaryKind.cli),
      '2.2.0',
    );
  });

  test('setAcpDefaultFor writes the matching preference', () async {
    final cubit = await makeCubit();
    await cubit.load();
    await cubit.setAcpDefaultFor(const AgentId('cursor'), false);
    expect(cubit.acpDefaultFor(const AgentId('cursor')), isFalse);
    expect(
      cubit.state.preferences.acpDefaultFor(const AgentId('cursor')),
      isFalse,
    );
  });

  test('setDefaultTerminalShellPath persists and emits', () async {
    final cubit = await makeCubit();
    await cubit.load();
    final seen = <String>[];
    final sub = cubit.stream.listen(
      (state) => seen.add(state.preferences.defaultTerminalShellPath),
    );
    await cubit.setDefaultTerminalShellPath('/bin/bash');
    expect(cubit.state.preferences.defaultTerminalShellPath, '/bin/bash');
    await Future<void>.delayed(Duration.zero);
    expect(seen, contains('/bin/bash'));
    await sub.cancel();
  });
}
