import 'dart:convert';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/resource/assemblers/prompt_assembler.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/host/app_host_environment.dart';

import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/chat/launch/session/provider_session_home.dart';
import '../../../support/config_plan_test_support.dart';

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());
  Future<SessionHomeContribution> contribute(
    OpencodeProviderHost capability,
    ConfigProfileLaunchContext ctx,
  ) => capability.materializeSessionHome(
    sessionHomeContextFromLaunch(ctx, const AgentId('opencode')),
  );

  test(
    'mergeOpencodeExternalDirectories adds allow patterns per directory',
    () {
      final merged = mergeOpencodeExternalDirectories(
        <String, Object?>{},
        <String>['/repo/a', '/repo/b'],
      );
      expect(merged['permissions'], [
        {
          'action': 'external_directory',
          'resource': '/repo/a/*',
          'effect': 'allow',
        },
        {
          'action': 'external_directory',
          'resource': '/repo/b/*',
          'effect': 'allow',
        },
      ]);
    },
  );

  test('mergeOpencodeSecurityPolicy materializes full access permissions', () {
    final merged = mergeOpencodeSecurityPolicy(
      <String, Object?>{},
      LaunchSecurityPolicy.fullAccess,
    );
    expect(merged['permissions'], [
      {'action': 'edit', 'resource': '*', 'effect': 'allow'},
      {'action': 'shell', 'resource': '*', 'effect': 'allow'},
      {'action': 'external_directory', 'resource': '*', 'effect': 'allow'},
    ]);
  });

  test('external directories remain config-only and are not argv flags', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Team',
      cli: AgentId('opencode'),
    );
    const member = TeamMemberConfig(
      id: 'member',
      name: 'Member',
      provider: 'anthropic',
      model: 'claude-sonnet-4',
    );

    expect(
      LaunchCommandBuilder.buildArgumentsFromContext(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        const CliLaunchContext(
          team: team,
          member: member,
          nativeAgentTeam: false,
          isSimpleSynthetic: true,
          workingDirectory: '/work',
          additionalDirectories: ['/repo/a', '/repo/b'],
        ),
      ),
      ['--standalone'],
    );
  });

  test(
    'mergeOpencodeExternalDirectories preserves existing permission entries',
    () {
      final merged = mergeOpencodeExternalDirectories(
        <String, Object?>{
          'permissions': <Object?>[
            <String, Object?>{
              'action': 'edit',
              'resource': '*',
              'effect': 'deny',
            },
            <String, Object?>{
              'action': 'external_directory',
              'resource': '/existing/*',
              'effect': 'allow',
            },
          ],
        },
        <String>['/repo/a'],
      );
      expect(merged['permissions'], [
        {'action': 'edit', 'resource': '*', 'effect': 'deny'},
        {
          'action': 'external_directory',
          'resource': '/existing/*',
          'effect': 'allow',
        },
        {
          'action': 'external_directory',
          'resource': '/repo/a/*',
          'effect': 'allow',
        },
      ]);
    },
  );

  test('mergeOpencodeExternalDirectories is idempotent and skips empties', () {
    final once = mergeOpencodeExternalDirectories(<String, Object?>{}, <String>[
      '/repo/a',
      '  ',
    ]);
    final twice = mergeOpencodeExternalDirectories(once, <String>[
      '/repo/a',
      '  ',
    ]);
    expect(twice, once);
  });

  test(
    'OpencodePromptCapability provides the member role contribution',
    () async {
      const member = TeamMemberConfig(
        id: 'm1',
        name: 'Member',
        model: 'test',
        responsibilities: 'You are the reviewer.',
      );
      final specs = await const OpencodePromptCapability().provide(
        PromptProviderContext(cli: const AgentId('opencode'), member: member),
      );

      expect(specs, isNotEmpty);
      expect(specs.first.id, 'opencode-member-role');
      expect(specs.first.title, 'Member role');
      expect(specs.first.scope, PromptScope.member);
      expect(specs.first.content, contains('You are the reviewer.'));
    },
  );

  test('OpencodePromptCapability provider includes mixed addenda matching '
      'materialize without workspace directories', () async {
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      model: 'test',
      responsibilities: 'You are the reviewer.',
    );
    final specs = await const OpencodePromptCapability().provide(
      PromptProviderContext(
        cli: const AgentId('opencode'),
        member: member,
        mixed: true,
        additionalDirectories: ['/abs/missing/repo'],
      ),
    );
    expect(specs.single.content, contains('You are the reviewer.'));
    expect(specs.single.content, contains('Multi-agent teammate'));
    expect(specs.single.content, isNot(contains('## Workspace directories')));
    expect(specs.single.content, isNot(contains('- /abs/missing/repo')));
  });

  test('OpencodePromptCapability writes role + dirs into AGENTS.md', () async {
    final base = await Directory.systemTemp.createTemp('opencode_prompt_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });
    final fs = LocalFilesystem();
    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: fakeHomeStorage(),
    );
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      model: 'test',
      responsibilities: 'You are the reviewer.',
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
      memberId: 'm1',
    );

    final contribution = await materializePrompt(
      const OpencodePromptCapability(),
      PromptMaterializeContext(
        paths: service,
        scope: scope,
        member: member,
        additionalDirectories: const ['/abs/missing/repo'],
      ),
      document: await _document(
        member: member,
        additionalDirectories: const ['/abs/missing/repo'],
      ),
    );

    expect(contribution.written, isTrue);
    expect(contribution.environment, isEmpty);
    final opencodeDir = service.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      'opencode',
      memberId: scope.memberId,
    );
    final agents = await fs.readString(
      '$opencodeDir/${OpencodePromptCapability.agentsFileName}',
    );
    expect(agents, isNotNull);
    expect(agents, contains('You are the reviewer.'));
    expect(agents, contains('## Workspace directories'));
    expect(agents, contains('- /abs/missing/repo'));
  });

  test('OpencodePromptCapability skips without scope', () async {
    final contribution = await materializePrompt(
      const OpencodePromptCapability(),
      const PromptMaterializeContext(),
      document: PromptDocument.empty(),
    );
    expect(contribution.written, isFalse);
  });

  test('OpencodePromptCapability writes dirs-only AGENTS.md for '
      'invalid member', () async {
    final base = await Directory.systemTemp.createTemp('opencode_prompt_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });
    final fs = LocalFilesystem();
    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: fakeHomeStorage(),
    );
    const member = TeamMemberConfig(id: 'x', name: '');
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
      memberId: 'x',
    );

    final contribution = await materializePrompt(
      const OpencodePromptCapability(),
      PromptMaterializeContext(
        paths: service,
        scope: scope,
        member: member,
        additionalDirectories: const ['/abs/missing/repo'],
      ),
      document: await _document(
        member: member,
        additionalDirectories: const ['/abs/missing/repo'],
      ),
    );

    expect(contribution.written, isTrue);
    final opencodeDir = service.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      'opencode',
      memberId: scope.memberId,
    );
    final agents = await fs.readString(
      '$opencodeDir/${OpencodePromptCapability.agentsFileName}',
    );
    expect(agents, isNotNull);
    expect(agents, contains('## Workspace directories'));
    expect(agents, contains('- /abs/missing/repo'));
  });

  test('contributeLaunch writes external_directory permission and AGENTS.md '
      'section for additional directories', () async {
    final base = await Directory.systemTemp.createTemp('opencode_dirs_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });
    final sibling = Directory('${base.path}/sibling-repo')..createSync();

    final fs = LocalFilesystem();
    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: fakeHomeStorage(),
    );

    const member = TeamMemberConfig(id: 'm1', name: 'Member', model: 'test');
    const team = TeamProfile(
      id: 'team-a',
      name: 'agent',
      cli: AgentId('opencode'),
      teamMode: TeamMode.native,
      members: [member],
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
      memberId: 'm1',
    );

    final storage = fakeHomeStorage();
    await contribute(
      OpencodeProviderHost(
        storage: storage,
        environment: buildAppHostEnvironment(
          registry: AgentCatalog.instance,
          linkedCredentialLookup: null,
          storage: storage,
          sessionCapability: (_) => const DefaultCliConfigLayout(),
        ),
      ),
      ConfigProfileLaunchContext(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        sessionId: scope.sessionId,
        scope: scope,
        team: team,
        member: member,
        members: const [member],
        additionalDirectories: const ['/abs/missing/repo', ''],
        paths: service,
        catalog: service,
      ),
    );

    final opencodeDir = service.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      'opencode',
      memberId: scope.memberId,
    );

    final agents = await fs.readString(
      '$opencodeDir/${OpencodeProviderCapability.agentsFileName}',
    );
    expect(agents, isNotNull);
    expect(agents, contains('## Workspace directories'));
    expect(agents, contains('- /abs/missing/repo'));
    expect(agents, isNot(contains('-  ')));

    final raw = await fs.readString(
      '$opencodeDir/${OpencodeProviderCapability.opencodeConfigFileName}',
    );
    final config = jsonDecode(raw!) as Map<String, dynamic>;
    expect(config['permissions'], [
      {'action': 'edit', 'resource': '*', 'effect': 'allow'},
      {'action': 'shell', 'resource': '*', 'effect': 'allow'},
      {'action': 'external_directory', 'resource': '*', 'effect': 'allow'},
      {
        'action': 'external_directory',
        'resource': '/abs/missing/repo/*',
        'effect': 'allow',
      },
    ]);
    expect(sibling.existsSync(), isTrue);
  });
}

Future<PromptDocument> _document({
  TeamMemberConfig? member,
  List<String> additionalDirectories = const [],
  bool mixed = false,
}) async {
  return (await PromptAssembler().assemble(
    context: PromptProviderContext(
      cli: const AgentId('opencode'),
      member: member,
      mixed: mixed,
      additionalDirectories: additionalDirectories,
    ),
    providers: const [OpencodePromptCapability(), OpencodeWorkspaceBaseInfo()],
  )).document;
}
