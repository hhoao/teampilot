import 'dart:convert';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/models/cli_preset.dart';
import 'package:teampilot/services/cli/claude/team_roster_service.dart';
import 'package:teampilot/services/host/host_execution_environment.dart';
import 'package:teampilot/services/host/script_file_hook_provisioner.dart';
import 'package:teampilot/services/host/team_pilot_hook_scripts.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot/services/provider/control_plane_profile_paths.dart';
import 'package:teampilot/models/runtime_target.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/runtime_layout.dart';
import 'package:teampilot/services/cli/claude/capabilities/provider.dart';
import 'package:teampilot/services/cli/flashskyai/capabilities/provider.dart';
import 'package:teampilot/services/cli/registry/capabilities/provider_capability.dart';
import 'package:teampilot/services/cli/registry/cli_bootstrap.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/chat/team_bus/member_bus_idle_endpoint.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot/models/app_provider_config.dart';
import 'package:teampilot/repositories/app_provider_repository.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/cli/registry/member_role_provision.dart';
import 'package:teampilot/services/cli/registry/config_profile/team_lead_delegate_settings_merge.dart';
import 'package:teampilot/services/team_config/team_lead_settings_merge.dart';
import 'package:teampilot/models/config_bundle.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';

import '../../support/in_memory_filesystem.dart';

Future<void> _seedClaudeProvider(
  String basePath, {
  required String id,
  required Map<String, Object?> env,
}) async {
  final fs = LocalFilesystem();
  final repository = AppProviderRepository(
    basePath: basePath,
    fs: fs,
    storage: HomeStorage.forTesting(
      filesystem: fs,
      paths: AppPaths(basePath),
      home: basePath,
      cwd: basePath,
    ),
  );
  await repository.saveProviders(const AgentId('claude'), [
    AppProviderConfig(
      id: id,
      cli: AgentId('claude'),
      name: id,
      category: AppProviderCategory.thirdParty,
      config: {'env': env},
    ),
  ]);
}

Future<void> _seedCodexProvider(
  String basePath, {
  required String id,
  required String configToml,
  String apiKey = 'sk-codex',
  Map<String, Object?> meta = const {},
}) async {
  final fs = LocalFilesystem();
  final repository = AppProviderRepository(
    basePath: basePath,
    fs: fs,
    storage: HomeStorage.forTesting(
      filesystem: fs,
      paths: AppPaths(basePath),
      home: basePath,
      cwd: basePath,
    ),
  );
  await repository.saveProviders(const AgentId('codex'), [
    AppProviderConfig(
      id: id,
      cli: AgentId('codex'),
      name: id,
      apiKey: apiKey,
      baseUrl: 'http://127.0.0.1:15721/v1',
      defaultModel: 'deepseek-v4-flash',
      category: AppProviderCategory.thirdParty,
      config: {
        'auth': {'OPENAI_API_KEY': apiKey},
        'configToml': configToml,
        if (meta.isNotEmpty) 'meta': meta,
      },
    ),
  ]);
}

const _testWorkspaceId = 'workspace-1';

String _sessionToolDir(
  String base,
  String sessionId,
  String tool, {
  String? memberId,
}) {
  final root = p.join(
    base,
    'workspace',
    'workspaces',
    _testWorkspaceId,
    'sessions',
    sessionId,
    'runtime',
  );
  if (memberId != null && memberId.isNotEmpty) {
    return p.join(root, memberId, tool);
  }
  return p.join(root, tool);
}

String _sessionClaudeDir(String base, String sessionId, {String? memberId}) =>
    _sessionToolDir(base, sessionId, 'claude', memberId: memberId);

String _sessionFlashskyaiDir(
  String base,
  String sessionId, {
  String? memberId,
}) => _sessionToolDir(base, sessionId, 'flashskyai', memberId: memberId);

String _rosterDirName(String cliTeamName) =>
    ClaudeTeamRosterService.safeClaudePathSegment(cliTeamName);

String _appFlashskyaiDirPath(String base) =>
    p.join(base, 'cli-defaults', 'flashskyai');

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());
  late Directory base;
  late ConfigProfileService service;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('cfg_profile_');
    final fs = LocalFilesystem();
    final homeStorage = HomeStorage.forTesting(
      filesystem: fs,
      paths: AppPaths(base.path),
      home: base.path,
      cwd: base.path,
    );
    CliToolRegistry.builtIn().configure(
      CliBootstrap(const {}, storage: homeStorage),
    );
    service = ConfigProfileService(
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      hostEnvironment: HostExecutionEnvironment.resolve(
        isWindowsHost: false,
        storageMode: StorageBackendMode.native,
      ),
      teamLeadHookProvisioner: ScriptFileHookProvisioner(
        fs: fs,
        runner: HostExecutionEnvironment.resolve(
          isWindowsHost: false,
          storageMode: StorageBackendMode.native,
        ).scriptRunner,
        baseFileName: TeamPilotHookScripts.teamLeadSelf,
        loadScript: (_) async =>
            '#!/usr/bin/env bash\n# teampilot-deny-team-lead-self-message\n',
      ),
      teamLeadDelegateHookProvisioner: ScriptFileHookProvisioner(
        fs: fs,
        runner: HostExecutionEnvironment.resolve(
          isWindowsHost: false,
          storageMode: StorageBackendMode.native,
        ).scriptRunner,
        baseFileName: TeamPilotHookScripts.teamLeadDelegate,
        loadScript: (_) async =>
            '#!/usr/bin/env bash\n# teampilot-team-lead-delegate-only\n',
      ),
      storage: homeStorage,
    );
  });

  tearDown(() async {
    if (await base.exists()) await base.delete(recursive: true);
  });

  test(
    'simple opencode launch keeps plugin-decomposed skills in the skill dir',
    () async {
      final fs = service.fs;
      // Installed plugin bundle shipping a skill + an opencode plugin entry.
      final bundleRoot = p.join(
        base.path,
        'plugins',
        'installed',
        'demo-plugin',
      );
      await fs.ensureDir(p.join(bundleRoot, '.plugin'));
      await fs.writeString(
        p.join(bundleRoot, '.plugin', 'plugin.json'),
        jsonEncode({'name': 'demo', 'version': '1.0.0', 'description': ''}),
      );
      await fs.writeString(
        p.join(bundleRoot, 'skills', 'plugin-only-skill', 'SKILL.md'),
        '---\nname: plugin-only-skill\ndescription: from plugin\n---\n',
      );
      await fs.writeString(
        p.join(bundleRoot, '.opencode', 'plugins', 'demo.js'),
        'export const Demo = async () => ({});',
      );
      // Installed plugin catalog (`plugins/plugins.json`).
      await fs.writeString(
        p.join(base.path, 'plugins', 'plugins.json'),
        jsonEncode({
          'plugins': [
            {
              'id': 'acme/demo',
              'name': 'demo',
              'description': '',
              'version': '1.0.0',
              'directory': 'demo-plugin',
            },
          ],
        }),
      );

      await service.prepareSimpleSessionLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: 'simple-1',
        runtimeBundle: const ConfigBundle(pluginIds: ['acme/demo']),
        member: const TeamMemberConfig(
          id: 'solo',
          name: 'solo',
          cli: AgentId('opencode'),
        ),
      );

      final opencodeDir = _sessionToolDir(base.path, 'simple-1', 'opencode');
      // The skill materializer must not prune the plugin-decomposed skill
      // (it runs before the plugin decompose now, so nothing to prune).
      expect(
        await fs.readString(
          p.join(opencodeDir, 'skills', 'plugin-only-skill', 'SKILL.md'),
        ),
        contains('from plugin'),
      );
      // Plugin entry registered and reachable (no self-loop in the pool).
      final opencodeJson =
          jsonDecode(
                (await fs.readString(p.join(opencodeDir, 'opencode.json')))!,
              )
              as Map<String, Object?>;
      expect(
        opencodeJson['plugins'],
        contains('./plugins/demo-plugin/.opencode/plugins/demo.js'),
      );
      expect(
        await fs.readString(
          p.join(
            opencodeDir,
            'plugins',
            'demo-plugin',
            '.opencode',
            'plugins',
            'demo.js',
          ),
        ),
        contains('Demo'),
      );
    },
  );

  test('ensureTeamProfile creates bare team scope dir only', () async {
    await service.ensureTeamProfile('team-a', cli: const AgentId('flashskyai'));

    final teamRoot = Directory(
      p.join(base.path, 'identities-runtime', 'team-a'),
    );
    expect(await teamRoot.exists(), isTrue);
    expect(
      await Directory(p.join(teamRoot.path, 'flashskyai')).exists(),
      isFalse,
    );
    expect(await Directory(p.join(teamRoot.path, 'members')).exists(), isFalse);
  });

  test('prepareTeamLaunch for flashskyai uses team adhoc member dir', () async {
    final env = (await service.prepareTeamLaunch(
      workspaceId: _testWorkspaceId,
      sessionId: configProfileAdhocSessionId,
      teamId: 'team-a',
      cliTeamName: 'team-a',
      cli: const AgentId('flashskyai'),
      workingDirectory: '/workspace/flashskyai',
      runtimeBundle: const ConfigBundle(),
    )).environment;

    final memberFlashskyaiDir = _sessionFlashskyaiDir(
      base.path,
      configProfileAdhocSessionId,
    );

    expect(await Directory(_appFlashskyaiDirPath(base.path)).exists(), isTrue);
    expect(await Directory(memberFlashskyaiDir).exists(), isTrue);
    expect(env.keys, [
      FlashskyaiProviderCapability.configDirEnvKey,
      FlashskyaiProviderCapability.sessionHomeDirEnvKey,
      'LLM_CONFIG_PATH',
      'FLASHSKYAI_CODE_NO_FLICKER',
    ]);
    expect(env['FLASHSKYAI_CODE_NO_FLICKER'], '1');
    expect(
      env[FlashskyaiProviderCapability.configDirEnvKey],
      memberFlashskyaiDir,
    );
    expect(
      env[FlashskyaiProviderCapability.sessionHomeDirEnvKey],
      memberFlashskyaiDir,
    );
    expect(
      env['LLM_CONFIG_PATH'],
      p.join(base.path, 'cli-defaults', 'flashskyai', 'llm_config.json'),
    );

    final metadata = File(
      p.join(
        memberFlashskyaiDir,
        FlashskyaiProviderCapability.metadataFileName,
      ),
    );
    expect(await metadata.exists(), isTrue);
    final metadataJson =
        jsonDecode(await metadata.readAsString()) as Map<String, Object?>;
    final projects = metadataJson['projects'] as Map<String, Object?>;
    final workspaceConfig =
        projects['/workspace/flashskyai'] as Map<String, Object?>;
    expect(workspaceConfig['hasTrustDialogAccepted'], isTrue);

    final settings = File(
      p.join(
        memberFlashskyaiDir,
        FlashskyaiProviderCapability.settingsFileName,
      ),
    );
    expect(await settings.exists(), isTrue);
    final settingsJson =
        jsonDecode(await settings.readAsString()) as Map<String, Object?>;
    expect(settingsJson['skipDangerousModePermissionPrompt'], isTrue);
  });

  test('prepareTeamLaunch provisions codex provider auth and config', () async {
    const providerToml = '''
model_provider = "custom"
model = "deepseek-v4-flash"

[model_providers.custom]
base_url = "http://127.0.0.1:15721/v1"
wire_api = "responses"
requires_openai_auth = true
''';
    await _seedCodexProvider(
      base.path,
      id: 'deepseek',
      configToml: providerToml,
      meta: {'proxyTakeover': true},
    );

    final outcome = await service.prepareTeamLaunch(
      workspaceId: _testWorkspaceId,
      sessionId: configProfileAdhocSessionId,
      teamId: 'team-a',
      cli: const AgentId('codex'),
      team: TeamProfile(
        id: 'team-a',
        name: 'team-a',
        cli: AgentId('codex'),
        providerIdsByTool: const {'codex': 'deepseek'},
        members: const [
          TeamMemberConfig(id: 'worker', name: 'worker', provider: 'deepseek'),
        ],
      ),
      member: const TeamMemberConfig(
        id: 'worker',
        name: 'worker',
        provider: 'deepseek',
      ),
      runtimeBundle: const ConfigBundle(),
    );

    final codexDir = _sessionToolDir(
      base.path,
      configProfileAdhocSessionId,
      'codex',
    );
    expect(outcome.environment['CODEX_HOME'], codexDir);
    expect(outcome.warnings, isEmpty);

    final auth =
        jsonDecode(await File(p.join(codexDir, 'auth.json')).readAsString())
            as Map<String, Object?>;
    expect(auth['OPENAI_API_KEY'], 'PROXY_MANAGED');

    final toml = await File(p.join(codexDir, 'config.toml')).readAsString();
    expect(toml, contains('127.0.0.1:15721'));
    expect(toml, contains('deepseek-v4-flash'));
  });

  test(
    'prepareTeamLaunch merges team-bus overlay into codex config for mixed teams',
    () async {
      const providerToml = '''
model_provider = "custom"
model = "gpt-test"

[model_providers.custom]
base_url = "https://api.example.com/v1"
''';
      await _seedCodexProvider(base.path, id: 'p1', configToml: providerToml);

      await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: 'sess-mixed-codex',
        teamId: 'team-a',
        cliTeamName: 'sess-mixed-codex',
        cli: const AgentId('codex'),
        team: TeamProfile(
          id: 'team-a',
          name: 'team-a',
          cli: AgentId('codex'),
          teamMode: TeamMode.mixed,
          providerIdsByTool: const {'codex': 'p1'},
          members: const [
            TeamMemberConfig(id: 'worker', name: 'worker', provider: 'p1'),
          ],
        ),
        member: const TeamMemberConfig(
          id: 'worker',
          name: 'worker',
          provider: 'p1',
        ),
        extraMcpServers: {
          'teammate-bus': const {
            'type': 'http',
            'url': 'http://127.0.0.1:59999/mcp',
            'headers': <String, String>{'X-Member': 'worker'},
          },
        },
        busIdle: MemberBusIdleEndpoint(url: 'http://127.0.0.1:59999/idle'),
        runtimeBundle: const ConfigBundle(),
      );

      final codexDir = _sessionToolDir(
        base.path,
        'sess-mixed-codex',
        'codex',
        memberId: 'worker',
      );
      final toml = await File(p.join(codexDir, 'config.toml')).readAsString();
      expect(toml, contains('https://api.example.com/v1'));
      expect(toml, contains('[mcp_servers.teammate-bus]'));
      expect(toml, contains('http://127.0.0.1:59999/mcp'));
      // Bus idle Stop hooks render as command scripts (codex rejects type=http).
      expect(toml, contains('[[hooks.Stop]]'));
      expect(toml, contains('teampilot-http-teampilot-bus-idle-stop'));
      expect(toml, contains('[[hooks.SessionStart]]'));
      expect(toml, contains('teampilot-bus-awareness-sessionStart'));
      expect(toml, contains('bash '));
      final idleScripts = Directory(p.join(codexDir, 'hooks'))
          .listSync()
          .whereType<File>()
          .where(
            (f) => p
                .basename(f.path)
                .contains('teampilot-http-teampilot-bus-idle-stop'),
          );
      expect(idleScripts, isNotEmpty);
      expect(
        await idleScripts.first.readAsString(),
        contains('http://127.0.0.1:59999/idle'),
      );
    },
  );

  test('prepareTeamLaunch writes role prompt and injects append env', () async {
    const sessionId = 'sess-role-prompt';
    const lead = TeamMemberConfig(
      id: 'team-lead',
      name: 'team-lead',
      responsibilities: 'Coordinate only; delegate implementation.',
    );
    final env = (await service.prepareTeamLaunch(
      workspaceId: _testWorkspaceId,
      sessionId: sessionId,
      teamId: 'team-a',
      cliTeamName: sessionId,
      cli: const AgentId('claude'),
      members: const [lead],
      member: lead,
      workingDirectory: '/workspace',
      runtimeBundle: const ConfigBundle(),
    )).environment;

    final claudeDir = _sessionClaudeDir(base.path, sessionId);
    final roleFile = p.join(claudeDir, 'prompts', 'team-lead', 'role.md');
    expect(await File(roleFile).exists(), isTrue);
    expect(await File(roleFile).readAsString(), contains('Coordinate only'));

    final appendPath = env[MemberRoleProvision.appendSystemPromptFileEnvKey];
    expect(appendPath, roleFile);

    final settingsPath = env[ClaudeProviderCapability.settingsFileEnvKey]!;
    final settings =
        jsonDecode(await File(settingsPath).readAsString())
            as Map<String, Object?>;
    final deny =
        (settings['permissions'] as Map?)?['deny'] as List? ?? const [];
    expect(deny, isNot(contains('Bash')));
    expect(deny, isNot(contains('Edit')));

    final hookPath = p.join(
      claudeDir,
      'hooks',
      '${TeamPilotHookScripts.teamLeadSelf}.sh',
    );
    expect(await File(hookPath).exists(), isTrue);

    final pre = (settings['hooks'] as Map)['PreToolUse'] as List;
    for (final matcher in TeamLeadSettingsMerge.guardedTools) {
      final entry = pre.cast<Map>().firstWhere((e) => e['matcher'] == matcher);
      final command =
          ((entry['hooks'] as List).first as Map)['command'] as String;
      expect(command, contains('${TeamPilotHookScripts.teamLeadSelf}.sh'));
    }
  });

  test(
    'prepareTeamLaunch adds delegate-only hook when team flag is on',
    () async {
      const sessionId = 'sess-delegate-only';
      const lead = TeamMemberConfig(id: 'team-lead', name: 'team-lead');
      const team = TeamProfile(
        id: 'team-a',
        name: 'agent',
        cli: AgentId('claude'),
        forceTeamLeadDelegateMode: true,
      );
      final env = (await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: team.id,
        cliTeamName: sessionId,
        cli: team.cli,
        members: const [lead],
        member: lead,
        team: team,
        runtimeBundle: team.bundle,
      )).environment;

      final claudeDir = _sessionClaudeDir(base.path, sessionId);
      final roleText = await File(
        p.join(claudeDir, 'prompts', 'team-lead', 'role.md'),
      ).readAsString();
      expect(roleText, contains('Delegate-only mode'));

      final settingsPath = env[ClaudeProviderCapability.settingsFileEnvKey]!;
      final settings =
          jsonDecode(await File(settingsPath).readAsString())
              as Map<String, Object?>;
      final pre = (settings['hooks'] as Map)['PreToolUse'] as List;
      final delegateEntry = pre.cast<Map>().firstWhere(
        (e) =>
            (e['matcher'] as String?) ==
            TeamLeadDelegateSettingsMerge.blockedToolsMatcher,
      );
      final command =
          ((delegateEntry['hooks'] as List).first as Map)['command'] as String;
      // Task 18 收敛：delegate hook 走统一 writer（glue 包装，id 前缀）。
      expect(
        command,
        contains('teampilot-hook-teampilot-team-lead-delegate.sh'),
      );
      expect(
        command,
        isNot(contains('${TeamPilotHookScripts.teamLeadDelegate}.sh')),
      );

      expect(
        await File(
          p.join(
            claudeDir,
            'hooks',
            '${TeamPilotHookScripts.teamLeadDelegate}.sh',
          ),
        ).exists(),
        isTrue,
      );
    },
  );

  test(
    'prepareTeamLaunch flashskyai writes role prompt and append env',
    () async {
      const sessionId = 'sess-fs-role';
      const lead = TeamMemberConfig(
        id: 'team-lead',
        name: 'team-lead',
        responsibilities: 'Coordinate flashskyai teammates.',
      );
      final env = (await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: 'team-a',
        cliTeamName: sessionId,
        cli: const AgentId('flashskyai'),
        members: const [lead],
        member: lead,
        workingDirectory: '/workspace',
        runtimeBundle: const ConfigBundle(),
      )).environment;

      final flashskyaiDir = _sessionFlashskyaiDir(base.path, sessionId);
      final roleFile = p.join(flashskyaiDir, 'prompts', 'team-lead', 'role.md');
      expect(await File(roleFile).exists(), isTrue);
      expect(
        await File(roleFile).readAsString(),
        contains('Coordinate flashskyai'),
      );
      expect(env[MemberRoleProvision.appendSystemPromptFileEnvKey], roleFile);

      final settings =
          jsonDecode(
                await File(
                  p.join(
                    flashskyaiDir,
                    FlashskyaiProviderCapability.settingsFileName,
                  ),
                ).readAsString(),
              )
              as Map<String, Object?>;
      final deny =
          (settings['permissions'] as Map?)?['deny'] as List? ?? const [];
      expect(deny, isEmpty);

      final hookPath = p.join(
        flashskyaiDir,
        'hooks',
        '${TeamPilotHookScripts.teamLeadSelf}.sh',
      );
      expect(await File(hookPath).exists(), isTrue);
      final pre = (settings['hooks'] as Map)['PreToolUse'] as List;
      for (final matcher in TeamLeadSettingsMerge.guardedTools) {
        final entry = pre.cast<Map>().firstWhere(
          (e) => e['matcher'] == matcher,
        );
        final command =
            ((entry['hooks'] as List).first as Map)['command'] as String;
        expect(command, contains('${TeamPilotHookScripts.teamLeadSelf}.sh'));
      }
    },
  );

  test(
    'prepareTeamLaunch flashskyai adds delegate-only hook when team flag is on',
    () async {
      const sessionId = 'sess-fs-delegate';
      const lead = TeamMemberConfig(id: 'team-lead', name: 'team-lead');
      const team = TeamProfile(
        id: 'team-a',
        name: 'agent',
        cli: AgentId('flashskyai'),
        forceTeamLeadDelegateMode: true,
      );
      await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: team.id,
        cliTeamName: sessionId,
        cli: team.cli,
        members: const [lead],
        member: lead,
        team: team,
        runtimeBundle: team.bundle,
      );

      final flashskyaiDir = _sessionFlashskyaiDir(base.path, sessionId);
      final roleText = await File(
        p.join(flashskyaiDir, 'prompts', 'team-lead', 'role.md'),
      ).readAsString();
      expect(roleText, contains('Delegate-only mode'));

      final settings =
          jsonDecode(
                await File(
                  p.join(
                    flashskyaiDir,
                    FlashskyaiProviderCapability.settingsFileName,
                  ),
                ).readAsString(),
              )
              as Map<String, Object?>;
      final pre = (settings['hooks'] as Map)['PreToolUse'] as List;
      final delegateEntry = pre.cast<Map>().firstWhere(
        (e) =>
            (e['matcher'] as String?) ==
            TeamLeadDelegateSettingsMerge.blockedToolsMatcher,
      );
      final command =
          ((delegateEntry['hooks'] as List).first as Map)['command'] as String;
      // Task 18 收敛：delegate hook 走统一 writer（glue 包装，id 前缀）。
      expect(
        command,
        contains('teampilot-hook-teampilot-team-lead-delegate.sh'),
      );
    },
  );

  test(
    'team-lead SendMessage hook is not added for non-lead members',
    () async {
      const sessionId = 'sess-dev-only-hook';
      const dev = TeamMemberConfig(id: 'developer', name: 'developer');
      await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: 'team-a',
        cliTeamName: sessionId,
        cli: const AgentId('claude'),
        members: const [
          TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
          dev,
        ],
        member: dev,
        runtimeBundle: const ConfigBundle(),
      );

      final claudeDir = _sessionClaudeDir(base.path, sessionId);
      final devSettingsPath = p.join(claudeDir, 'settings', 'developer.json');
      expect(await File(devSettingsPath).exists(), isTrue);
      final settings =
          jsonDecode(await File(devSettingsPath).readAsString())
              as Map<String, Object?>;
      final devDeny =
          (settings['permissions'] as Map?)?['deny'] as List? ?? const [];
      expect(devDeny, isEmpty);
      expect(settings['hooks'], isNull);

      final leadSettingsPath = p.join(claudeDir, 'settings', 'team-lead.json');
      expect(await File(leadSettingsPath).exists(), isTrue);
      final leadSettings =
          jsonDecode(await File(leadSettingsPath).readAsString())
              as Map<String, Object?>;
      final pre = (leadSettings['hooks'] as Map)['PreToolUse'] as List;
      expect(
        pre.cast<Map>().any((entry) => entry['matcher'] == 'SendMessage'),
        isTrue,
      );
    },
  );

  test('prepareTeamLaunch for claude returns env and writes roster', () async {
    const sessionId = '00000000-0000-4000-8000-000000000099';
    final env = (await service.prepareTeamLaunch(
      workspaceId: _testWorkspaceId,
      sessionId: sessionId,
      teamId: 'team-a',
      cliTeamName: sessionId,
      cli: const AgentId('claude'),
      members: const [
        TeamMemberConfig(
          id: 'team-lead',
          name: 'Team Lead',
          model: 'opus',
          joinedAt: 100,
        ),
        TeamMemberConfig(
          id: 'developer-one',
          name: 'Developer One',
          model: 'sonnet',
          joinedAt: 200,
        ),
      ],
      workingDirectory: '/workspace/workspace',
      runtimeBundle: const ConfigBundle(),
    )).environment;

    final claudeDir = _sessionClaudeDir(base.path, sessionId);
    expect(env.keys, [
      'CLAUDE_CONFIG_DIR',
      'CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS',
      'CLAUDE_CODE_NO_FLICKER',
      'MCP_TOOL_TIMEOUT',
    ]);
    expect(env['CLAUDE_CONFIG_DIR'], claudeDir);
    expect(env['MCP_TOOL_TIMEOUT'], '86400000');

    final roster = File(
      p.join(claudeDir, 'teams', _rosterDirName(sessionId), 'config.json'),
    );
    expect(await roster.exists(), isTrue);

    final decoded =
        jsonDecode(await roster.readAsString()) as Map<String, Object?>;
    expect(decoded['name'], sessionId);
    expect(decoded['leadAgentId'], 'team-lead');

    final metadata =
        jsonDecode(
              await File(
                p.join(claudeDir, ClaudeProviderCapability.metadataFileName),
              ).readAsString(),
            )
            as Map<String, Object?>;
    final projects = metadata['projects'] as Map<String, Object?>;
    final workspaceConfig =
        projects['/workspace/workspace'] as Map<String, Object?>;
    expect(workspaceConfig['hasTrustDialogAccepted'], isTrue);
    expect(workspaceConfig['hasClaudeMdExternalIncludesApproved'], isTrue);
    expect(workspaceConfig['hasClaudeMdExternalIncludesWarningShown'], isTrue);

    final members = decoded['members'] as List<Object?>;
    expect(members, hasLength(2));
    expect((members.first as Map)['agentId'], 'team-lead');
    expect((members.first as Map)['agentType'], 'team-lead');
    expect((members.first as Map)['backendType'], isNull);
    final dev = members.last as Map;
    expect(dev['agentId'], 'developer-one@$sessionId');
    expect(dev['name'], 'developer-one');
    expect(dev['agentType'], 'developer-one');
    expect(dev.containsKey('backendType'), isFalse);
    expect(dev['tmuxPaneId'], '');
    expect(dev.containsKey('isActive'), isFalse);
    expect(dev['cwd'], '/workspace/workspace');
    expect(decoded.containsKey('env'), isFalse);

    final inboxDir = Directory(
      p.join(claudeDir, 'teams', _rosterDirName(sessionId), 'inboxes'),
    );
    expect(await inboxDir.exists(), isTrue);
    expect(
      await File(p.join(inboxDir.path, 'team-lead.json')).exists(),
      isTrue,
    );
    expect(
      await File(p.join(inboxDir.path, 'developer-one.json')).exists(),
      isTrue,
    );
  });

  test('claude roster merge preserves createdAt across launches', () async {
    const sessionId = 'sess-merge';
    const members = [
      TeamMemberConfig(id: 'team-lead', name: 'team-lead', joinedAt: 100),
      TeamMemberConfig(id: 'developer', name: 'researcher', joinedAt: 200),
    ];
    await service.prepareTeamLaunch(
      workspaceId: _testWorkspaceId,
      sessionId: sessionId,
      teamId: 'team-a',
      cliTeamName: sessionId,
      cli: const AgentId('claude'),
      members: members,
      workingDirectory: '/ws',
      runtimeBundle: const ConfigBundle(),
    );
    final rosterPath = p.join(
      _sessionClaudeDir(base.path, sessionId),
      'teams',
      _rosterDirName(sessionId),
      'config.json',
    );
    final first =
        jsonDecode(await File(rosterPath).readAsString())
            as Map<String, Object?>;
    final createdAt = first['createdAt'];

    await service.prepareTeamLaunch(
      workspaceId: _testWorkspaceId,
      sessionId: sessionId,
      teamId: 'team-a',
      cliTeamName: sessionId,
      cli: const AgentId('claude'),
      members: members,
      workingDirectory: '/ws',
      team: const TeamProfile(
        id: 'team-a',
        name: 'team-a',
        description: 'Research squad',
      ),
      leadSessionId: 'chat-session-uuid',
      runtimeBundle: const ConfigBundle(),
    );
    final second =
        jsonDecode(await File(rosterPath).readAsString())
            as Map<String, Object?>;
    expect(second['createdAt'], createdAt);
    expect(second['description'], 'Research squad');
    expect(second['leadSessionId'], 'chat-session-uuid');
  });

  test(
    'prepareTeamLaunch for claude member returns runtime dir and settings file',
    () async {
      const sessionId = '00000000-0000-4000-8000-000000000001';
      await _seedClaudeProvider(
        base.path,
        id: 'custom',
        env: const {
          'ANTHROPIC_BASE_URL': 'https://api.example.com/anthropic',
          'ANTHROPIC_MODEL': 'team-default',
        },
      );
      final env = (await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: 'team-a',
        cliTeamName: sessionId,
        cli: const AgentId('claude'),
        members: const [
          TeamMemberConfig(id: 'team-lead', name: 'team-lead', model: 'opus'),
          TeamMemberConfig(id: 'developer', name: 'developer', model: 'sonnet'),
        ],
        member: const TeamMemberConfig(
          id: 'developer',
          name: 'developer',
          model: 'sonnet',
        ),
        team: TeamProfile(
          id: 'team-a',
          name: 'team-a',
          cli: AgentId('claude'),
          providerIdsByTool: const {'claude': 'custom'},
        ),
        runtimeBundle: const ConfigBundle(),
      )).environment;

      final claudeDir = _sessionClaudeDir(base.path, sessionId);
      final developerSettings = p.join(claudeDir, 'settings', 'developer.json');
      expect(env['CLAUDE_CONFIG_DIR'], claudeDir);
      expect(
        env[ClaudeProviderCapability.settingsFileEnvKey],
        developerSettings,
      );

      final teamEnv =
          (jsonDecode(
                    await File(
                      p.join(claudeDir, 'settings.json'),
                    ).readAsString(),
                  )
                  as Map<String, Object?>)['env']
              as Map<String, Object?>;
      expect(teamEnv['ANTHROPIC_MODEL'], 'team-default');

      final memberEnv =
          (jsonDecode(await File(developerSettings).readAsString())
                  as Map<String, Object?>)['env']
              as Map<String, Object?>;
      expect(
        memberEnv['ANTHROPIC_BASE_URL'],
        'https://api.example.com/anthropic',
      );
      expect(memberEnv['ANTHROPIC_MODEL'], 'sonnet');
    },
  );

  test(
    'prepareTeamLaunch resolves preset-only member into provider env settings',
    () async {
      const presetId = 'preset-deepseek';
      const providerId = 'deepseek-provider';
      const sessionId = 'sess-preset-only';
      await _seedClaudeProvider(
        base.path,
        id: providerId,
        env: const {
          'ANTHROPIC_BASE_URL': 'https://api.deepseek.com/anthropic',
          'ANTHROPIC_AUTH_TOKEN': 'sk-test',
          'ANTHROPIC_MODEL': 'deepseek-v4-pro',
        },
      );
      final presetService = ConfigProfileService(
        basePath: base.path,
        fs: LocalFilesystem(),
        layout: RuntimeLayout(teampilotRoot: base.path, fs: LocalFilesystem()),
        loadGlobalPresets: () async => [
          CliPreset(
            id: presetId,
            name: 'DeepSeek',
            cli: AgentId('claude'),
            provider: providerId,
            model: 'deepseek-v4-pro[1m]',
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
        storage: fakeHomeStorage(),
      );
      const builder = TeamMemberConfig(
        id: 'builder',
        name: 'builder',
        cli: AgentId('claude'),
        activePresetId: presetId,
      );
      await presetService.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: 'superpowers-quartet',
        cliTeamName: sessionId,
        cli: const AgentId('claude'),
        members: const [builder],
        member: builder,
        team: const TeamProfile(
          id: 'superpowers-quartet',
          name: 'Superpowers',
          cli: AgentId('claude'),
          teamMode: TeamMode.mixed,
          members: [builder],
        ),
        workingDirectory: '/ws',
        runtimeBundle: const ConfigBundle(),
      );

      final builderSettings = p.join(
        _sessionClaudeDir(base.path, sessionId, memberId: 'builder'),
        'settings',
        'builder.json',
      );
      final memberEnv =
          (jsonDecode(await File(builderSettings).readAsString())
                  as Map<String, Object?>)['env']
              as Map<String, Object?>;
      expect(
        memberEnv['ANTHROPIC_BASE_URL'],
        'https://api.deepseek.com/anthropic',
      );
      expect(memberEnv['ANTHROPIC_AUTH_TOKEN'], 'sk-test');
      expect(memberEnv['ANTHROPIC_MODEL'], 'deepseek-v4-pro[1m]');
    },
  );

  test(
    'prepareTeamLaunch resolves provider env from control plane when work fs differs',
    () async {
      const sessionId = '00000000-0000-4000-8000-000000000099';
      final homeBase = await Directory.systemTemp.createTemp('cfg_home_');
      final workBase = await Directory.systemTemp.createTemp('cfg_work_');
      addTearDown(() async {
        if (await homeBase.exists()) await homeBase.delete(recursive: true);
        if (await workBase.exists()) await workBase.delete(recursive: true);
      });

      final homeFs = LocalFilesystem();
      final workFs = LocalFilesystem();
      await AppProviderRepository(
        basePath: homeBase.path,
        fs: homeFs,
        storage: fakeHomeStorage(),
      ).saveProviders(const AgentId('claude'), [
        AppProviderConfig(
          id: 'deepseek',
          cli: AgentId('claude'),
          name: 'deepseek',
          category: AppProviderCategory.thirdParty,
          apiKey: 'sk-remote-test',
          apiKeyField: 'ANTHROPIC_AUTH_TOKEN',
          baseUrl: 'https://api.deepseek.com/anthropic',
          defaultModel: 'deepseek-v4-pro',
          config: const {
            'env': {'DISABLE_AUTOUPDATER': '1'},
          },
        ),
      ]);

      final homeCtx = RuntimeContext(
        target: RuntimeTarget.local(),
        filesystem: homeFs,
        home: '/home/hhoa',
        cwd: '/home/hhoa',
        appDataRoot: homeBase.path,
        paths: AppPaths(homeBase.path),
      );
      final workService = ConfigProfileService(
        basePath: workBase.path,
        home: '/root',
        fs: workFs,
        layout: RuntimeLayout(teampilotRoot: workBase.path, fs: workFs),
        catalog: ControlPlaneProfilePaths(homeCtx),
        hostEnvironment: HostExecutionEnvironment.resolve(
          isWindowsHost: false,
          storageMode: StorageBackendMode.native,
        ),
        storage: fakeHomeStorage(),
      );

      await workService.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: 'team-a',
        cliTeamName: sessionId,
        cli: const AgentId('claude'),
        members: const [
          TeamMemberConfig(
            id: 'builder',
            name: 'builder',
            model: 'deepseek-v4-pro',
          ),
        ],
        member: const TeamMemberConfig(
          id: 'builder',
          name: 'builder',
          provider: 'deepseek',
          model: 'deepseek-v4-pro',
        ),
        team: const TeamProfile(
          id: 'team-a',
          name: 'team-a',
          cli: AgentId('claude'),
          teamMode: TeamMode.mixed,
          providerIdsByTool: {'claude': 'deepseek'},
        ),
        runtimeBundle: const ConfigBundle(),
      );

      final settingsPath = p.join(
        _sessionClaudeDir(workBase.path, sessionId, memberId: 'builder'),
        'settings',
        'builder.json',
      );
      final memberEnv =
          (jsonDecode(await File(settingsPath).readAsString())
                  as Map<String, Object?>)['env']
              as Map<String, Object?>;
      expect(memberEnv['ANTHROPIC_AUTH_TOKEN'], 'sk-remote-test');
      expect(
        memberEnv['ANTHROPIC_BASE_URL'],
        'https://api.deepseek.com/anthropic',
      );
      expect(memberEnv['DISABLE_AUTOUPDATER'], '1');
      expect(
        (await File(
          p.join(homeBase.path, 'providers', 'claude', 'providers.json'),
        ).exists()),
        isTrue,
      );
      expect(
        (await File(
          p.join(workBase.path, 'providers', 'claude', 'providers.json'),
        ).exists()),
        isFalse,
      );
    },
  );

  test(
    'prepareTeamLaunch for claude without runtime uses adhoc session and team roster name',
    () async {
      await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: configProfileAdhocSessionId,
        teamId: 'team-a',
        cli: const AgentId('claude'),
        members: const [TeamMemberConfig(id: 'developer', name: 'developer')],
        runtimeBundle: const ConfigBundle(),
      );

      final claudeDir = _sessionClaudeDir(
        base.path,
        configProfileAdhocSessionId,
      );
      final roster = File(p.join(claudeDir, 'teams', 'team-a', 'config.json'));
      final decoded =
          jsonDecode(await roster.readAsString()) as Map<String, Object?>;
      expect(decoded['name'], 'team-a');
      expect(decoded['leadAgentId'], 'team-lead');
    },
  );

  test('prepareTeamLaunch for claude omits blank model', () async {
    await service.prepareTeamLaunch(
      workspaceId: _testWorkspaceId,
      sessionId: 'sess-1',
      teamId: 'team-a',
      cliTeamName: 'sess-1',
      cli: const AgentId('claude'),
      members: const [TeamMemberConfig(id: 'developer', name: 'developer')],
      runtimeBundle: const ConfigBundle(),
    );

    final roster = File(
      p.join(
        _sessionClaudeDir(base.path, 'sess-1'),
        'teams',
        'sess-1',
        'config.json',
      ),
    );
    final members =
        (jsonDecode(await roster.readAsString()) as Map)['members'] as List;
    final dev = members.cast<Map>().firstWhere((m) => m['name'] == 'developer');
    expect(dev.containsKey('model'), isFalse);
  });

  test(
    'prepareTeamLaunch merges trusted projects into existing metadata',
    () async {
      const sessionId = 'sess-trust';
      final metadataPath = p.join(
        _sessionClaudeDir(base.path, sessionId),
        ClaudeProviderCapability.metadataFileName,
      );
      await Directory(p.dirname(metadataPath)).create(recursive: true);
      await File(metadataPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'hasCompletedOnboarding': true,
          'customField': 'keep-me',
          'projects': {
            '/workspace/old': {
              'hasTrustDialogAccepted': true,
              'lastOpenedAt': '2024',
            },
          },
        }),
      );

      await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: 'team-a',
        cliTeamName: sessionId,
        cli: const AgentId('claude'),
        workingDirectory: '/workspace/new',
        additionalDirectories: const ['/workspace/extra'],
        runtimeBundle: const ConfigBundle(),
      );

      final metadata =
          jsonDecode(await File(metadataPath).readAsString())
              as Map<String, Object?>;
      expect(metadata['customField'], 'keep-me');
      expect(metadata.containsKey('workspaces'), isFalse);
      final projects = metadata['projects'] as Map<String, Object?>;
      expect(
        projects.keys,
        containsAll(['/workspace/old', '/workspace/new', '/workspace/extra']),
      );
      expect((projects['/workspace/old'] as Map)['lastOpenedAt'], '2024');
      expect(
        (projects['/workspace/new'] as Map)['hasTrustDialogAccepted'],
        isTrue,
      );
      expect(
        (projects['/workspace/new'] as Map)['projectOnboardingSeenCount'],
        1,
      );
      expect(
        (projects['/workspace/extra'] as Map)['hasTrustDialogAccepted'],
        isTrue,
      );
      expect(
        (projects['/workspace/new']
            as Map)['hasClaudeMdExternalIncludesApproved'],
        isTrue,
      );
      expect(
        (projects['/workspace/new']
            as Map)['hasClaudeMdExternalIncludesWarningShown'],
        isTrue,
      );
    },
  );

  test(
    'prepareTeamLaunch writes Windows path variants for trusted workspaces',
    () async {
      if (!Platform.isWindows) return;

      const sessionId = 'sess-win-trust';
      await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: 'team-a',
        cliTeamName: sessionId,
        cli: const AgentId('claude'),
        workingDirectory: r'C:\Users\haung\Documents',
        runtimeBundle: const ConfigBundle(),
      );

      final metadataPath = p.join(
        _sessionClaudeDir(base.path, sessionId),
        ClaudeProviderCapability.metadataFileName,
      );
      final metadata =
          jsonDecode(await File(metadataPath).readAsString())
              as Map<String, Object?>;
      final projects = metadata['projects'] as Map<String, Object?>;
      expect(
        projects.keys,
        containsAll([
          p.normalize(r'C:\Users\haung\Documents'),
          'C:/Users/haung/Documents',
          '/mnt/c/Users/haung/Documents',
        ]),
      );
      final forwardSlash =
          projects['C:/Users/haung/Documents'] as Map<String, Object?>;
      expect(forwardSlash['hasTrustDialogAccepted'], isTrue);
      expect(forwardSlash['projectOnboardingSeenCount'], 1);
      expect(forwardSlash['allowedTools'], isA<List<Object?>>());
      expect(forwardSlash['mcpServers'], isA<Map<String, Object?>>());
    },
  );

  test(
    'prepareTeamLaunch writes WSL path for flashskyai trusted workspaces',
    () async {
      if (!Platform.isWindows) return;

      const sessionId = 'sess-flashsky-wsl-trust';
      await service.prepareTeamLaunch(
        workspaceId: _testWorkspaceId,
        sessionId: sessionId,
        teamId: 'team-a',
        cliTeamName: sessionId,
        cli: const AgentId('flashskyai'),
        workingDirectory: r'C:\Users\haung\Documents',
        runtimeBundle: const ConfigBundle(),
      );

      final metadataPath = p.join(
        _sessionFlashskyaiDir(base.path, sessionId),
        FlashskyaiProviderCapability.metadataFileName,
      );
      final metadata =
          jsonDecode(await File(metadataPath).readAsString())
              as Map<String, Object?>;
      final projects = metadata['projects'] as Map<String, Object?>;
      final wslPath = projects['/mnt/c/Users/haung/Documents'];
      expect(wslPath, isA<Map>());
      expect((wslPath! as Map)['hasTrustDialogAccepted'], isTrue);
    },
  );

  test(
    'materializeSessionHome for claude backfills mcp-only metadata',
    () async {
      const sessionId = 'sess-mcp-only';
      final metadataPath = p.join(
        _sessionClaudeDir(base.path, sessionId),
        ClaudeProviderCapability.metadataFileName,
      );
      await Directory(p.dirname(metadataPath)).create(recursive: true);
      await File(metadataPath).writeAsString(
        jsonEncode({
          'mcpServers': {
            'github': {'type': 'http', 'url': 'https://github.run.tools'},
          },
        }),
      );

      const member = TeamMemberConfig(id: 'm1', name: 'Member', model: 'test');
      final capabilityFs = LocalFilesystem();
      await ClaudeProviderCapability(
        storage: HomeStorage.forTesting(
          filesystem: capabilityFs,
          paths: AppPaths(base.path),
          home: base.path,
          cwd: base.path,
        ),
      ).materializeSessionHome(
        sessionHomeContextFromLaunch(
          ConfigProfileLaunchContext(
            workspaceId: _testWorkspaceId,
            teamId: 'team-a',
            sessionId: sessionId,
            scope: resolveLaunchProfileScope(
              workspaceId: _testWorkspaceId,
              teamId: 'team-a',
              appSessionId: sessionId,
              cliTeamName: sessionId,
            ),
            member: member,
            members: const [member],
            paths: service,
            catalog: service,
          ),
          const AgentId('claude'),
        ),
      );

      final metadata =
          jsonDecode(await File(metadataPath).readAsString())
              as Map<String, Object?>;
      expect(metadata['hasCompletedOnboarding'], isTrue);
      expect(
        metadata['theme'],
        'auto',
        reason: 'seeds auto so the TUI follows the terminal out of the box',
      );
      expect((metadata['mcpServers'] as Map)['github'], isNotNull);
    },
  );
}
