import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../support/test_agent_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  const member = TeamMemberConfig(
    id: 'member-1',
    name: 'planner',
    provider: 'anthropic',
    model: 'sonnet',
    agent: 'builder',
  );

  test('builds required flashskyai arguments for a member', () {
    const team = TeamProfile(
      id: '1',
      name: 'agent',
      cli: AgentId('flashskyai'),
    );

    expect(
      LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        CliLaunchContext(
          team: team,
          member: member,
          workingDirectory: '/home/hhoa/git/agent',
        ),
      ),
      [
        '--dir',
        '/home/hhoa/git/agent',
        '--team',
        'agent',
        '--member',
        'member-1',
        '--provider',
        'anthropic',
        '--model',
        'sonnet',
        '--agent',
        'builder',
        '--dangerously-skip-permissions',
      ],
    );
  });

  test('uses registered launch providers', () {
    final registry = TestAgentCatalog()
      ..register(
        _FakeLaunchTool(
          const AgentId('flashskyai'),
          const _FakeLaunchProvider(),
        ),
      );

    expect(
      LaunchCommandBuilder.buildArgumentsFromContext(
        const CliLaunchContext(
          team: TeamProfile(
            id: 'provider-team',
            name: 'provider-team',
            cli: AgentId('flashskyai'),
          ),
          member: member,
          nativeAgentTeam: false,
          isSimpleSynthetic: true,
        ),
        executionCapabilities: registry,
      ),
      ['--provider-only'],
    );
  });

  test('rejects a missing tool definition with a typed capability error', () {
    final registry = TestAgentCatalog();

    expect(
      () => LaunchCommandBuilder.buildArgumentsFromContext(
        const CliLaunchContext(
          team: TeamProfile(
            id: 'missing-team',
            name: 'missing-team',
            cli: AgentId('codex'),
          ),
          member: member,
          nativeAgentTeam: false,
          isSimpleSynthetic: true,
        ),
        executionCapabilities: registry,
      ),
      throwsA(
        isA<CliLaunchCapabilityException>()
            .having(
              (error) => error.cli.value,
              'cli',
              const AgentId('codex').value,
            )
            .having(
              (error) => error.contributionKey,
              'contribution key',
              'tool-definition',
            )
            .having(
              (error) => error.reason,
              'reason',
              contains('not registered'),
            ),
      ),
    );
  });

  test('rejects a non-launchable tool definition with a typed error', () {
    final registry = TestAgentCatalog()
      ..register(
        const _FakeLaunchTool(
          AgentId('codex'),
          _FakeLaunchProvider(),
          isLaunchSupported: false,
        ),
      );

    expect(
      () => LaunchCommandBuilder.buildArgumentsFromContext(
        const CliLaunchContext(
          team: TeamProfile(
            id: 'non-launchable-team',
            name: 'non-launchable-team',
            cli: AgentId('codex'),
          ),
          member: member,
        ),
        executionCapabilities: registry,
      ),
      throwsA(
        isA<CliLaunchCapabilityException>()
            .having(
              (error) => error.cli.value,
              'cli',
              const AgentId('codex').value,
            )
            .having(
              (error) => error.contributionKey,
              'contribution key',
              'tool-definition',
            )
            .having(
              (error) => error.reason,
              'reason',
              contains('not launch-supported'),
            ),
      ),
    );
  });

  test('rejects a tool with no launch argument providers', () {
    final registry = TestAgentCatalog()
      ..register(const _FakeLegacyTool(AgentId('codex')));

    expect(
      () => LaunchCommandBuilder.buildArgumentsFromContext(
        const CliLaunchContext(
          team: TeamProfile(
            id: 'legacy-team',
            name: 'legacy-team',
            cli: AgentId('codex'),
          ),
          member: member,
          nativeAgentTeam: false,
          isSimpleSynthetic: true,
        ),
        executionCapabilities: registry,
      ),
      throwsA(
        isA<CliLaunchCapabilityException>()
            .having(
              (error) => error.cli.value,
              'cli',
              const AgentId('codex').value,
            )
            .having(
              (error) => error.contributionKey,
              'contribution key',
              'launch-arg-provider',
            )
            .having(
              (error) => error.reason,
              'reason',
              contains('no CLI launch argument providers'),
            ),
      ),
    );
  });

  test('rejects native teams for CLIs without native team support', () {
    expect(
      () => LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        const CliLaunchContext(
          team: TeamProfile(
            id: 'native-codex',
            name: 'native-codex',
            cli: AgentId('codex'),
            teamMode: TeamMode.native,
          ),
          member: member,
        ),
      ),
      throwsA(
        isA<CliLaunchCapabilityException>()
            .having(
              (error) => error.cli.value,
              'cli',
              const AgentId('codex').value,
            )
            .having(
              (error) => error.contributionKey,
              'contributionKey',
              'team-mode',
            ),
      ),
    );
  });

  test('allows simple synthetic native team when nativeAgentTeam is false', () {
    expect(
      LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        const CliLaunchContext(
          team: TeamProfile(
            id: 'simple-codex',
            name: 'simple-codex',
            cli: AgentId('codex'),
            teamMode: TeamMode.native,
          ),
          member: member,
          nativeAgentTeam: false,
          isSimpleSynthetic: true,
        ),
      ),
      [
        '-m',
        'sonnet',
        '--dangerously-bypass-approvals-and-sandbox',
        '--dangerously-bypass-hook-trust',
      ],
    );
  });

  test('rejects a real native team even when nativeAgentTeam is false', () {
    expect(
      () => LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        const CliLaunchContext(
          team: TeamProfile(
            id: 'native-codex-false-override',
            name: 'native-codex-false-override',
            cli: AgentId('codex'),
            teamMode: TeamMode.native,
          ),
          member: member,
          nativeAgentTeam: false,
        ),
      ),
      throwsA(
        isA<CliLaunchCapabilityException>().having(
          (error) => error.contributionKey,
          'contributionKey',
          'team-mode',
        ),
      ),
    );
  });

  test('direct context and prepared command share the assembled argv', () {
    const team = TeamProfile(
      id: 'context-team',
      name: 'context-team',
      cli: AgentId('flashskyai'),
    );
    const context = CliLaunchContext(
      team: team,
      member: member,
      sessionTeam: 'runtime-team',
      additionalDirectories: ['/work/shared'],
      fixedSessionId: 'fixed-id',
    );

    final direct = LaunchCommandBuilder.buildArgumentsFromContext(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      context,
    );
    final command = LaunchCommandBuilder.prepareTuiLaunchCommand(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      cliRegistry: AgentCatalog.instance,
      executable: 'flashskyai',
      launchContext: context,
      workingDirectory: '/work',
      fixedSessionId: 'fixed-id',
      extraEnvironment: const {},
    );

    expect(command.arguments, direct);
    expect(
      LaunchCommandBuilder.preview(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        team,
        member,
        sessionTeam: 'runtime-team',
        executable: 'flashskyai',
        additionalDirectories: const ['/work/shared'],
        fixedSessionId: 'fixed-id',
      ),
      'flashskyai --session-id fixed-id --add-dir /work/shared '
      '--team runtime-team --member member-1 --provider anthropic '
      '--model sonnet --agent builder --dangerously-skip-permissions',
    );
  });

  test('omits --dir when workingDirectory is empty', () {
    const team = TeamProfile(
      id: '1',
      name: 'agent',
      cli: AgentId('flashskyai'),
    );

    expect(
      LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        CliLaunchContext(team: team, member: member),
      ),
      [
        '--team',
        'agent',
        '--member',
        'member-1',
        '--provider',
        'anthropic',
        '--model',
        'sonnet',
        '--agent',
        'builder',
        '--dangerously-skip-permissions',
      ],
    );
  });

  test('adds --loop after --member when team.loop is set', () {
    const team = TeamProfile(
      id: '1',
      name: 'agent',
      cli: AgentId('flashskyai'),
      loop: false,
    );

    expect(
      LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        CliLaunchContext(team: team, member: member),
      ),
      [
        '--team',
        'agent',
        '--member',
        'member-1',
        '--loop',
        'false',
        '--provider',
        'anthropic',
        '--model',
        'sonnet',
        '--agent',
        'builder',
        '--dangerously-skip-permissions',
      ],
    );
  });

  test('adds --dangerously-skip-permissions for fixed full access', () {
    const team = TeamProfile(
      id: '1',
      name: 'agent',
      cli: AgentId('flashskyai'),
    );
    const risky = TeamMemberConfig(
      id: 'member-1',
      name: 'planner',
      provider: 'anthropic',
      model: 'sonnet',
      agent: 'builder',
    );

    expect(
      LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        CliLaunchContext(team: team, member: risky),
      ),
      [
        '--team',
        'agent',
        '--member',
        'member-1',
        '--provider',
        'anthropic',
        '--model',
        'sonnet',
        '--agent',
        'builder',
        '--dangerously-skip-permissions',
      ],
    );
  });

  test('merges team and member extra arguments', () {
    const team = TeamProfile(
      id: '1',
      name: 'agent',
      cli: AgentId('flashskyai'),
      extraArgs: '--permission-mode acceptEdits',
    );
    const reviewer = TeamMemberConfig(
      id: 'member-2',
      name: 'reviewer',
      extraArgs: '--continue --system-prompt "be careful"',
    );

    expect(
      LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        CliLaunchContext(
          team: team,
          member: reviewer,
          workingDirectory: '/home/hhoa/git/agent',
        ),
      ),
      [
        '--dir',
        '/home/hhoa/git/agent',
        '--team',
        'agent',
        '--member',
        'member-2',
        '--dangerously-skip-permissions',
        '--permission-mode',
        'acceptEdits',
        '--continue',
        '--system-prompt',
        'be careful',
      ],
    );
  });

  test('quotes command preview for display', () {
    const team = TeamProfile(
      id: '1',
      name: 'hello team',
      cli: AgentId('flashskyai'),
    );
    const reviewer = TeamMemberConfig(id: 'member-2', name: 'code reviewer');

    expect(
      LaunchCommandBuilder.preview(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        team,
        reviewer,
        executable: 'flashskyai',
      ),
      "flashskyai --team 'hello team' --member member-2 --dangerously-skip-permissions",
    );
  });

  test('preview honours the supplied executable path', () {
    const team = TeamProfile(
      id: '1',
      name: 'agent',
      cli: AgentId('flashskyai'),
    );
    const planner = TeamMemberConfig(id: 'm', name: 'planner');

    expect(
      LaunchCommandBuilder.preview(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        team,
        planner,
        executable: '/opt/custom/flashskyai',
      ),
      '/opt/custom/flashskyai --team agent --member m --dangerously-skip-permissions',
    );
  });

  test('mixed member cli overrides; native ignores member cli', () {
    const member = TeamMemberConfig(
      id: 'm',
      name: 'planner',
      provider: 'anthropic',
      model: 'sonnet',
      agent: 'builder',
      cli: AgentId('flashskyai'),
    );
    const nativeClaude = TeamProfile(
      id: '1',
      name: 'agent',
      cli: AgentId('claude'),
    );
    const mixedClaude = TeamProfile(
      id: '1',
      name: 'agent',
      cli: AgentId('claude'),
      teamMode: TeamMode.mixed,
    );

    expect(
      LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        CliLaunchContext(team: nativeClaude, member: member),
      ),
      contains('--team-name'),
    );
    final mixedArgs = LaunchCommandBuilder.buildArgumentsFromContext(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      CliLaunchContext(team: mixedClaude, member: member),
    );
    expect(mixedArgs, isNot(contains('--team')));
    expect(mixedArgs, isNot(contains('--team-name')));
    expect(
      mixedArgs,
      containsAllInOrder(['--provider', 'anthropic', '--model', 'sonnet']),
    );
  });

  test('preview delegates argument construction for Claude teams', () {
    const team = TeamProfile(id: '1', name: 'agent', cli: AgentId('claude'));
    const planner = TeamMemberConfig(
      id: 'm',
      name: 'planner',
      provider: 'anthropic',
      model: 'sonnet',
      agent: 'builder',
    );

    expect(
      LaunchCommandBuilder.preview(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        team,
        planner,
        executable: 'claude',
      ),
      'claude --team-name agent --agent-name m '
      '--agent-id m@agent --model sonnet --dangerously-skip-permissions',
    );
  });

  test(
    'launch passes Claude settings as argument and strips internal env',
    () async {
      const team = TeamProfile(id: '1', name: 'agent', cli: AgentId('claude'));
      List<String>? capturedArgs;
      Map<String, String>? capturedEnv;

      try {
        await LaunchCommandBuilder.launch(
          team,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          cliRegistry: AgentCatalog.instance,
          member: member,
          executable: 'claude',
          launchInExternalTerminal: false,
          extraEnvironment: const {
            'CLAUDE_CONFIG_DIR': '/tmp/team/claude',
            ClaudeProviderCapability.settingsFileEnvKey:
                '/tmp/team/claude/settings/planner.json',
          },
          starter:
              (
                executable,
                arguments, {
                workingDirectory,
                runInShell = false,
                environment,
                includeParentEnvironment = true,
              }) async {
                capturedArgs ??= List<String>.from(arguments);
                capturedEnv ??= environment == null
                    ? null
                    : Map<String, String>.from(environment);
                throw const ProcessException('stop', []);
              },
        );
      } on ProcessException {
        // Expected: the fake starter records launch data, then prevents spawn.
      }

      expect(
        capturedArgs,
        containsAllInOrder([
          '--settings',
          '/tmp/team/claude/settings/planner.json',
        ]),
      );
      expect(capturedEnv?['CLAUDE_CONFIG_DIR'], '/tmp/team/claude');
      expect(
        capturedEnv?.containsKey(ClaudeProviderCapability.settingsFileEnvKey),
        isFalse,
      );
    },
  );

  test(
    'launch passes append-system-prompt-file and strips internal env',
    () async {
      const team = TeamProfile(id: '1', name: 'agent', cli: AgentId('claude'));
      List<String>? capturedArgs;
      Map<String, String>? capturedEnv;

      try {
        await LaunchCommandBuilder.launch(
          team,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          cliRegistry: AgentCatalog.instance,
          member: member,
          executable: 'claude',
          launchInExternalTerminal: false,
          extraEnvironment: const {
            'CLAUDE_CONFIG_DIR': '/tmp/team/claude',
            MemberRoleProvision.appendSystemPromptFileEnvKey:
                '/tmp/team/claude/prompts/team-lead/role.md',
          },
          starter:
              (
                executable,
                arguments, {
                workingDirectory,
                runInShell = false,
                environment,
                includeParentEnvironment = true,
              }) async {
                capturedArgs ??= List<String>.from(arguments);
                capturedEnv ??= environment == null
                    ? null
                    : Map<String, String>.from(environment);
                throw const ProcessException('stop', []);
              },
        );
      } on ProcessException {
        // Expected.
      }

      expect(
        capturedArgs,
        containsAllInOrder([
          '--append-system-prompt-file',
          '/tmp/team/claude/prompts/team-lead/role.md',
        ]),
      );
      expect(
        capturedEnv?.containsKey(
          MemberRoleProvision.appendSystemPromptFileEnvKey,
        ),
        isFalse,
      );
    },
  );

  test(
    'external terminal fallback forwards the assembled argv unchanged',
    () async {
      const team = TeamProfile(
        id: 'external-team',
        name: 'external-team',
        cli: AgentId('flashskyai'),
      );
      List<String>? capturedArgs;

      try {
        await LaunchCommandBuilder.launch(
          team,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          cliRegistry: AgentCatalog.instance,
          member: member,
          executable: 'flashskyai',
          workingDirectory: '/work/project',
          additionalDirectories: const ['/work/shared'],
          fixedSessionId: 'fixed-id',
          starter:
              (
                executable,
                arguments, {
                workingDirectory,
                runInShell = false,
                environment,
                includeParentEnvironment = true,
              }) async {
                if (executable == 'flashskyai') {
                  capturedArgs = List<String>.from(arguments);
                }
                throw const ProcessException('stop', []);
              },
        );
      } on ProcessException {
        // Expected: the fake starter prevents every external terminal spawn and
        // the final direct spawn.
      }

      expect(
        capturedArgs,
        LaunchCommandBuilder.buildArgumentsFromContext(
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          const CliLaunchContext(
            team: team,
            member: member,
            workingDirectory: '/work/project',
            additionalDirectories: ['/work/shared'],
            fixedSessionId: 'fixed-id',
          ),
        ),
      );
    },
  );

  test('static splitArgs preserves quoted and escaped token boundaries', () {
    expect(
      LaunchCommandBuilder.splitArgs(
        r'''--label "two words" --path=one\ two 'quoted value' ''',
      ),
      ['--label', 'two words', r'--path=one two', 'quoted value'],
    );
  });

  test('workingDirectoryForProcess uses native Windows cwd for WSL PTY', () {
    if (!Platform.isWindows) return;
    final cwd = LaunchCommandBuilder.workingDirectoryForProcess(
      '/mnt/c/Users/dev/repo',
      dialect: PathDialect.wsl,
    );
    expect(cwd, isNot(startsWith('/')));
    expect(Directory(cwd).existsSync(), isTrue);
  });

  test('workingDirectoryForProcess uses native Windows cwd for Git Bash', () {
    if (!Platform.isWindows) return;
    final cwd = LaunchCommandBuilder.workingDirectoryForProcess(
      '/c/Users/dev/repo',
      dialect: PathDialect.msys,
    );
    expect(cwd, isNot(startsWith('/')));
    expect(Directory(cwd).existsSync(), isTrue);
  });

  test('spellEnvironmentForProcess translates host values for a dialect', () {
    expect(
      LaunchCommandBuilder.spellEnvironmentForProcess(
        const {'CLAUDE_CONFIG_DIR': r'C:\Users\dev\.claude'},
        addressing: PathAddressing.windows,
        dialect: PathDialect.msys,
      ),
      {'CLAUDE_CONFIG_DIR': '/c/Users/dev/.claude'},
    );
    expect(
      LaunchCommandBuilder.spellEnvironmentForProcess(
        const {'CLAUDE_CONFIG_DIR': r'C:\Users\dev\.claude'},
        addressing: PathAddressing.windows,
        dialect: PathDialect.wsl,
      ),
      {'CLAUDE_CONFIG_DIR': '/mnt/c/Users/dev/.claude'},
    );
  });
}

final class _FakeLaunchTool implements TestCliTool {
  const _FakeLaunchTool(
    this.id,
    this.provider, {
    this.isLaunchSupported = true,
  });

  @override
  final AgentId id;

  final CliLaunchArgProvider provider;

  @override
  List<AgentCapability> get capabilities => [
    const FullAccessOnlyCliLaunchSecurityCapability(),
    provider,
  ];

  @override
  final bool isLaunchSupported;
}

final class _FakeLaunchProvider implements CliLaunchArgProvider {
  const _FakeLaunchProvider();

  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(
    CliLaunchContext context,
  ) => [
    CliLaunchArgContribution(
      key: 'provider-only',
      phase: LaunchArgPhase.behavior,
      args: ['--provider-only'],
    ),
  ];
}

final class _FakeLegacyTool implements TestCliTool {
  const _FakeLegacyTool(this.id);

  @override
  final AgentId id;

  @override
  List<AgentCapability> get capabilities => const [];

  @override
  bool get isLaunchSupported => true;
}
