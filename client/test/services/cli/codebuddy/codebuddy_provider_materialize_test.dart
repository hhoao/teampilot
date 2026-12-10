import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/chat/launch/session/provider_session_home.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

void main() {
  Future<SessionHomeContribution> contribute(
    CodebuddyProviderHost capability,
    ConfigProfileLaunchContext ctx,
  ) => capability.materializeSessionHome(
    sessionHomeContextFromLaunch(ctx, const AgentId('codebuddy')),
  );

  test('materializes CODEBUDDY_CONFIG_DIR and the provider model', () async {
    final base = await Directory.systemTemp.createTemp('codebuddy_cap_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    final fs = LocalFilesystem();
    final storage = fakeHomeStorage();
    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: storage,
    );
    final capability = CodebuddyProviderHost(
      storage: storage,
      catalog: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: base.path,
        fs: fs,
        storage: storage,
      ),
    );
    final providersPath = p.join(
      base.path,
      'providers',
      'codebuddy',
      'providers.json',
    );
    await fs.ensureDir(p.dirname(providersPath));
    await fs.atomicWrite(
      providersPath,
      jsonEncode({
        'providers': {
          'custom-endpoint': {
            'id': 'custom-endpoint',
            'cli': 'codebuddy',
            'name': 'Custom',
          },
        },
      }),
    );

    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      provider: 'custom-endpoint',
      model: 'gpt-5',
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
    );

    final contribution = await contribute(
      capability,
      ConfigProfileLaunchContext(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        sessionId: scope.sessionId,
        scope: scope,
        member: member,
        members: const [member],
        workingDirectory: '/workspace/workspace',
        paths: service,
        catalog: service,
      ),
    );

    final expectedDir = p.join(
      base.path,
      'workspace',
      'workspaces',
      'workspace-1',
      'sessions',
      'session-1',
      'runtime',
      'codebuddy',
    );
    expect(
      contribution.environment[CodebuddySessionHomeMaterializer
          .configDirEnvKey],
      expectedDir,
    );
  });

  test(
    'mixed seats deny CLI-native team tools via settings permissions.deny',
    () async {
      final base = await Directory.systemTemp.createTemp('codebuddy_cap_');
      addTearDown(() async {
        if (await base.exists()) await base.delete(recursive: true);
      });

      final fs = LocalFilesystem();
      final storage = fakeHomeStorage(appDataRoot: base.path);
      final service = ConfigProfileService(
        cliRegistry: AgentCatalog.instance,
        basePath: base.path,
        fs: fs,
        layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
        storage: storage,
      );
      final capability = CodebuddyProviderHost(
        storage: storage,
        catalog: createAppProviderRepository(
          linkedCredentialLookup: null,
          basePath: base.path,
          fs: fs,
          storage: storage,
        ),
      );
      const member = TeamMemberConfig(id: 'builder-0', name: 'Builder');
      const team = TeamProfile(
        id: 'team-a',
        name: 'Mixed',
        teamMode: TeamMode.mixed,
      );
      final scope = resolveLaunchProfileScope(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        appSessionId: 'session-1',
        cliTeamName: 'session-1',
      );

      final configDir = p.join(
        base.path,
        'workspace',
        'workspaces',
        'workspace-1',
        'sessions',
        'session-1',
        'runtime',
        'codebuddy',
      );
      await fs.ensureDir(configDir);
      await fs.atomicWrite(
        p.join(configDir, 'settings.json'),
        jsonEncode({
          'permissions': {
            'deny': ['UserRule'],
          },
        }),
      );

      await contribute(
        capability,
        ConfigProfileLaunchContext(
          workspaceId: 'workspace-1',
          teamId: 'team-a',
          sessionId: scope.sessionId,
          scope: scope,
          team: team,
          member: member,
          members: const [member],
          workingDirectory: '/workspace/workspace',
          paths: service,
          catalog: service,
        ),
      );

      final settings =
          jsonDecode((await fs.readString(p.join(configDir, 'settings.json')))!)
              as Map<String, Object?>;
      final deny = ((settings['permissions'] as Map)['deny'] as List)
          .cast<String>();
      expect(deny, contains('UserRule'), reason: 'user rules are preserved');
      expect(deny, containsAll(['TeamCreate', 'SendMessage', 'TaskList']));
      expect(deny, isNot(contains('Agent')), reason: 'workers keep subagents');
    },
  );

  test('mixed team-lead also loses the subagent tool', () async {
    final base = await Directory.systemTemp.createTemp('codebuddy_cap_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    final fs = LocalFilesystem();
    final storage = fakeHomeStorage(appDataRoot: base.path);
    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: storage,
    );
    final capability = CodebuddyProviderHost(
      storage: storage,
      catalog: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: base.path,
        fs: fs,
        storage: storage,
      ),
    );
    const member = TeamMemberConfig(id: 'team-lead', name: 'Lead');
    const team = TeamProfile(
      id: 'team-a',
      name: 'Mixed',
      teamMode: TeamMode.mixed,
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
    );

    final contribution = await contribute(
      capability,
      ConfigProfileLaunchContext(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        sessionId: scope.sessionId,
        scope: scope,
        team: team,
        member: member,
        members: const [member],
        workingDirectory: '/workspace/workspace',
        paths: service,
        catalog: service,
      ),
    );

    final configDir = contribution
        .environment[CodebuddySessionHomeMaterializer.configDirEnvKey]!;
    final settings =
        jsonDecode((await fs.readString(p.join(configDir, 'settings.json')))!)
            as Map<String, Object?>;
    final deny = ((settings['permissions'] as Map)['deny'] as List)
        .cast<String>();
    expect(deny, contains('Agent'));
  });

  test('personal sessions keep CLI-native team tools', () async {
    final base = await Directory.systemTemp.createTemp('codebuddy_cap_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    final fs = LocalFilesystem();
    final storage = fakeHomeStorage(appDataRoot: base.path);
    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: storage,
    );
    final capability = CodebuddyProviderHost(
      storage: storage,
      catalog: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: base.path,
        fs: fs,
        storage: storage,
      ),
    );
    const member = TeamMemberConfig(id: 'm1', name: 'Member');
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: '',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
    );

    final configDir = p.join(
      base.path,
      'workspace',
      'workspaces',
      'workspace-1',
      'sessions',
      'session-1',
      'runtime',
      'codebuddy',
    );
    await fs.ensureDir(configDir);
    await fs.atomicWrite(
      p.join(configDir, 'settings.json'),
      jsonEncode({'model': 'glm-5.3'}),
    );

    await contribute(
      capability,
      ConfigProfileLaunchContext(
        workspaceId: 'workspace-1',
        teamId: '',
        sessionId: scope.sessionId,
        scope: scope,
        member: member,
        members: const [member],
        workingDirectory: '/workspace/workspace',
        paths: service,
        catalog: service,
      ),
    );

    final settings =
        jsonDecode((await fs.readString(p.join(configDir, 'settings.json')))!)
            as Map<String, Object?>;
    expect(settings['permissions'], isNull);
  });

  test('writes settings.json + models.json for a custom provider', () async {
    final base = await Directory.systemTemp.createTemp('codebuddy_cap_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    final fs = LocalFilesystem();
    final memFs = InMemoryFilesystem();
    final storage = fakeHomeStorage(filesystem: memFs, appDataRoot: base.path);
    // Provider-scoped isolated credential (injected as CODEBUDDY_AUTH_TOKEN).
    final authPath = memFs.pathContext.join(
      base.path,
      'providers',
      'codebuddy',
      'custom-endpoint.auth.json',
    );
    await memFs.ensureDir(memFs.pathContext.dirname(authPath));
    await memFs.atomicWrite(
      authPath,
      jsonEncode({
        'accessToken': 'tok-custom',
        'expiresAt': DateTime.now()
            .add(const Duration(days: 10))
            .millisecondsSinceEpoch,
      }),
    );
    // Catalog row consumed by CodebuddyProviderSettingsResolver.
    final providersPath = p.join(
      base.path,
      'providers',
      'codebuddy',
      'providers.json',
    );
    await fs.ensureDir(p.dirname(providersPath));
    await fs.atomicWrite(
      providersPath,
      jsonEncode({
        'providers': {
          'custom-endpoint': {
            'id': 'custom-endpoint',
            'cli': 'codebuddy',
            'name': 'Custom',
            'baseUrl': 'https://api.example.com/v1',
            'apiKey': 'sk-secret',
          },
        },
      }),
    );

    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: storage,
    );
    final capability = CodebuddyProviderHost(
      storage: storage,
      catalog: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: base.path,
        fs: fs,
        storage: storage,
      ),
    );
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      provider: 'custom-endpoint',
      model: 'gpt-5',
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
    );

    final contribution = await contribute(
      capability,
      ConfigProfileLaunchContext(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        sessionId: scope.sessionId,
        scope: scope,
        member: member,
        members: const [member],
        workingDirectory: '/workspace/workspace',
        paths: service,
        catalog: service,
      ),
    );

    final configDir = contribution
        .environment[CodebuddySessionHomeMaterializer.configDirEnvKey]!;
    expect(contribution.environment['CODEBUDDY_API_KEY'], 'sk-secret');
    expect(
      contribution.environment['CODEBUDDY_BASE_URL'],
      'https://api.example.com/v1',
    );
    expect(contribution.environment['CODEBUDDY_AUTH_TOKEN'], 'tok-custom');

    final settings =
        jsonDecode((await fs.readString(p.join(configDir, 'settings.json')))!)
            as Map<String, Object?>;
    expect(settings['model'], 'gpt-5');

    final modelsRaw = (await fs.readString(p.join(configDir, 'models.json')))!;
    expect(
      modelsRaw,
      isNot(contains('sk-secret')),
      reason: 'the API key must stay in the process env',
    );
    final models = jsonDecode(modelsRaw) as Map<String, Object?>;
    final row = (models['models'] as List).single as Map<String, Object?>;
    expect(row['id'], 'gpt-5');
    expect(row['apiKey'], r'${CODEBUDDY_API_KEY}');
    expect(row['url'], 'https://api.example.com/v1/chat/completions');
  });

  test('pins the provider account region over a stale cached one', () async {
    final base = await Directory.systemTemp.createTemp('codebuddy_cap_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    final fs = LocalFilesystem();
    final memFs = InMemoryFilesystem();
    final storage = fakeHomeStorage(filesystem: memFs, appDataRoot: base.path);
    final authPath = memFs.pathContext.join(
      base.path,
      'providers',
      'codebuddy',
      'codebuddy.auth.json',
    );
    await memFs.ensureDir(memFs.pathContext.dirname(authPath));
    await memFs.atomicWrite(
      authPath,
      jsonEncode({
        'accessToken': 'tok-cn',
        'expiresAt': DateTime.now()
            .add(const Duration(days: 10))
            .millisecondsSinceEpoch,
        'domain': 'www.codebuddy.cn',
      }),
    );
    final providersPath = p.join(
      base.path,
      'providers',
      'codebuddy',
      'providers.json',
    );
    await fs.ensureDir(p.dirname(providersPath));
    await fs.atomicWrite(
      providersPath,
      jsonEncode({
        'providers': {
          'codebuddy': {'id': 'codebuddy', 'cli': 'codebuddy', 'name': 'CB'},
        },
      }),
    );

    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: storage,
    );
    final capability = CodebuddyProviderHost(
      storage: storage,
      catalog: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: base.path,
        fs: fs,
        storage: storage,
      ),
    );
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      provider: 'codebuddy',
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: 'team-a',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
    );
    final configDir = p.join(
      base.path,
      'workspace',
      'workspaces',
      'workspace-1',
      'sessions',
      'session-1',
      'runtime',
      'codebuddy',
    );
    // Region cached by an international account in an earlier launch.
    final cacheEntry = CodebuddyRegion.cacheEntryPath(
      fs.pathContext,
      configDir,
    );
    await fs.ensureDir(p.dirname(cacheEntry));
    await fs.writeString(cacheEntry, 'external');

    final contribution = await contribute(
      capability,
      ConfigProfileLaunchContext(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        sessionId: scope.sessionId,
        scope: scope,
        member: member,
        members: const [member],
        workingDirectory: '/workspace/workspace',
        paths: service,
        catalog: service,
      ),
    );

    expect(contribution.environment['CODEBUDDY_AUTH_TOKEN'], 'tok-cn');
    expect(
      contribution.environment[CodebuddyRegion.envKey],
      CodebuddyRegion.internal.value,
    );
    expect((await fs.stat(cacheEntry)).kind, FsEntityKind.notFound);
  });

  test('machine-login launches re-derive the region', () async {
    final base = await Directory.systemTemp.createTemp('codebuddy_cap_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    final fs = LocalFilesystem();
    final storage = fakeHomeStorage(appDataRoot: base.path);
    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: storage,
    );
    final capability = CodebuddyProviderHost(
      storage: storage,
      catalog: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: base.path,
        fs: fs,
        storage: storage,
      ),
    );
    const member = TeamMemberConfig(id: 'm1', name: 'Member');
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: '',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
    );
    final configDir = p.join(
      base.path,
      'workspace',
      'workspaces',
      'workspace-1',
      'sessions',
      'session-1',
      'runtime',
      'codebuddy',
    );
    final cacheEntry = CodebuddyRegion.cacheEntryPath(
      fs.pathContext,
      configDir,
    );
    await fs.ensureDir(p.dirname(cacheEntry));
    await fs.writeString(cacheEntry, 'internal');

    final contribution = await contribute(
      capability,
      ConfigProfileLaunchContext(
        workspaceId: 'workspace-1',
        teamId: '',
        sessionId: scope.sessionId,
        scope: scope,
        member: member,
        members: const [member],
        workingDirectory: '/workspace/workspace',
        paths: service,
        catalog: service,
      ),
    );

    expect(contribution.environment[CodebuddyRegion.envKey], isNull);
    expect(contribution.environment['CODEBUDDY_AUTH_TOKEN'], isNull);
    expect((await fs.stat(cacheEntry)).kind, FsEntityKind.notFound);
  });

  test('pins the member provider over the official default row', () async {
    final base = await Directory.systemTemp.createTemp('codebuddy_cap_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    final fs = LocalFilesystem();
    final memFs = InMemoryFilesystem();
    final storage = fakeHomeStorage(filesystem: memFs, appDataRoot: base.path);
    Future<void> writeAuth(String id, String token, String domain) async {
      final path = memFs.pathContext.join(
        base.path,
        'providers',
        'codebuddy',
        '$id.auth.json',
      );
      await memFs.ensureDir(memFs.pathContext.dirname(path));
      await memFs.atomicWrite(
        path,
        jsonEncode({
          'accessToken': token,
          'expiresAt': DateTime.now()
              .add(const Duration(days: 10))
              .millisecondsSinceEpoch,
          'domain': domain,
        }),
      );
    }

    await writeAuth('codebuddy', 'tok-cn', 'www.codebuddy.cn');
    await writeAuth('codebuddy-3', 'tok-ai', 'www.codebuddy.ai');
    final providersPath = p.join(
      base.path,
      'providers',
      'codebuddy',
      'providers.json',
    );
    await fs.ensureDir(p.dirname(providersPath));
    await fs.atomicWrite(
      providersPath,
      jsonEncode({
        'providers': {
          'codebuddy': {'id': 'codebuddy', 'cli': 'codebuddy', 'name': 'CB'},
          'codebuddy-3': {
            'id': 'codebuddy-3',
            'cli': 'codebuddy',
            'name': 'CB3',
          },
        },
      }),
    );

    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: storage,
    );
    final capability = CodebuddyProviderHost(
      storage: storage,
      catalog: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: base.path,
        fs: fs,
        storage: storage,
      ),
    );
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      provider: 'codebuddy-3',
      model: 'deepseek-v4.1-flash',
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: '',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
    );

    final contribution = await contribute(
      capability,
      ConfigProfileLaunchContext(
        workspaceId: 'workspace-1',
        teamId: '',
        sessionId: scope.sessionId,
        scope: scope,
        member: member,
        members: const [member],
        workingDirectory: '/workspace/workspace',
        paths: service,
        catalog: service,
      ),
    );

    expect(contribution.environment['CODEBUDDY_AUTH_TOKEN'], 'tok-ai');
    expect(
      contribution.environment[CodebuddyRegion.envKey],
      CodebuddyRegion.external.value,
    );
    final configDir = contribution
        .environment[CodebuddySessionHomeMaterializer.configDirEnvKey]!;
    final settings =
        jsonDecode((await fs.readString(p.join(configDir, 'settings.json')))!)
            as Map<String, Object?>;
    expect(settings['model'], 'deepseek-v4.1-flash');
  });

  test('rejects a pinned provider missing from the catalog', () async {
    final base = await Directory.systemTemp.createTemp('codebuddy_cap_');
    addTearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    final fs = LocalFilesystem();
    final storage = fakeHomeStorage(appDataRoot: base.path);
    final providersPath = p.join(
      base.path,
      'providers',
      'codebuddy',
      'providers.json',
    );
    await fs.ensureDir(p.dirname(providersPath));
    await fs.atomicWrite(
      providersPath,
      jsonEncode({
        'providers': {
          'codebuddy': {'id': 'codebuddy', 'cli': 'codebuddy', 'name': 'CB'},
        },
      }),
    );

    final service = ConfigProfileService(
      cliRegistry: AgentCatalog.instance,
      basePath: base.path,
      fs: fs,
      layout: RuntimeLayout(teampilotRoot: base.path, fs: fs),
      storage: storage,
    );
    final capability = CodebuddyProviderHost(
      storage: storage,
      catalog: createAppProviderRepository(
        linkedCredentialLookup: null,
        basePath: base.path,
        fs: fs,
        storage: storage,
      ),
    );
    const member = TeamMemberConfig(
      id: 'm1',
      name: 'Member',
      provider: 'codebuddy-3',
    );
    final scope = resolveLaunchProfileScope(
      workspaceId: 'workspace-1',
      teamId: '',
      appSessionId: 'session-1',
      cliTeamName: 'session-1',
    );

    await expectLater(
      contribute(
        capability,
        ConfigProfileLaunchContext(
          workspaceId: 'workspace-1',
          teamId: '',
          sessionId: scope.sessionId,
          scope: scope,
          member: member,
          members: const [member],
          workingDirectory: '/workspace/workspace',
          paths: service,
          catalog: service,
        ),
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('codebuddy-3'),
        ),
      ),
      reason: 'a mismatched provider must not launch the official account',
    );
  });
}
