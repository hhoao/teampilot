import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:convert';
import 'dart:io';

import 'package:teampilot_common/teampilot_common.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/home_storage.dart';

import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/chat/launch/session/provider_session_home.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

void main() {
  group('model catalog', () {
    test('parses agy models output (slug + label per line)', () {
      const output = '''
gemini-4-argon-high       Gemini 4 Argon (High)
gemini-3.8-flash-medium  Gemini 3.8 Flash (Medium)
''';
      expect(AntigravityModelCatalog.parseModels(output), [
        'gemini-4-argon-high',
        'gemini-3.8-flash-medium',
      ]);
    });

    test('parses slug-only lines and ignores blank lines', () {
      expect(
        AntigravityModelCatalog.parseModels(
          '\n  gemini-3.1-pro-high  \n\n  gemini-3.6-flash-high  \n',
        ),
        ['gemini-3.1-pro-high', 'gemini-3.6-flash-high'],
      );
    });

    test('falls back to the collapsed documented catalog', () {
      expect(AntigravityModelCatalog.fallback, [
        'gemini-4-argon',
        'gemini-3.8-flash',
        'gemini-3.7-flash',
        'gemini-3.6-flash',
        'gemini-3.1-pro',
      ]);
    });

    test('collapse strips a trailing CLI effort suffix', () {
      expect(
        AntigravityModelCatalog.collapse('gemini-3.8-flash-medium'),
        'gemini-3.8-flash',
      );
      expect(
        AntigravityModelCatalog.collapse('gemini-4-argon-high'),
        'gemini-4-argon',
      );
      expect(
        AntigravityModelCatalog.collapse('gemini-3.8-flash'),
        'gemini-3.8-flash',
      );
    });

    test('modelsFor returns the fallback catalog', () {
      expect(
        AntigravityModelCatalog.modelsFor(
          provider: null,
          providerId: 'antigravity',
        ),
        AntigravityModelCatalog.fallback,
      );
    });

    test('live catalog sources may return an empty snapshot', () async {
      const cap = AntigravityProviderCapability();
      final snapshot = await cap.loadFromLiveSources(
        ProviderCatalogLoadContext(
          fs: InMemoryFilesystem(),
          homeDirectory: '/home/test',
        ),
      );
      expect(snapshot.providers, isEmpty);
      expect(cap.catalogSources, isNotEmpty);
      expect(
        cap.catalogSources.single.modelsFor(
          provider: null,
          providerId: 'antigravity',
        ),
        AntigravityModelCatalog.fallback,
      );
    });

    test('the agy models listing replaces the fallback catalog', () async {
      final fs = InMemoryFilesystem();
      final service = AntigravityModelsService(
        fs: fs,
        basePath: '/app',
        executable: 'agy',
        processRunner:
            (executable, arguments, {environment, workingDirectory}) async =>
                const AntigravityModelsProcessResult(
                  exitCode: 0,
                  stdout:
                      'gemini-3.8-flash-high\tGemini 3.8 Flash (High)\n'
                      'claude-sonnet-4-6\tClaude Sonnet 4.6\n',
                  stderr: '',
                ),
      );
      await service.ensureLoaded(providerId: 'antigravity');
      final cap = AntigravityProviderCapability(modelsService: service);

      final models = cap.catalogSources.single.modelsFor(
        provider: null,
        providerId: 'antigravity',
      );

      expect(models, ['gemini-3.8-flash', 'claude-sonnet-4-6']);
      expect(models, isNot(contains('gemini-4-argon')));
      expect(cap, isA<RefreshableProviderModelCapability>());
    });

    test('refresh runs the agy models listing', () async {
      var calls = 0;
      final service = AntigravityModelsService(
        fs: InMemoryFilesystem(),
        basePath: '/app',
        executable: 'agy',
        processRunner:
            (executable, arguments, {environment, workingDirectory}) async {
              calls++;
              return const AntigravityModelsProcessResult(
                exitCode: 0,
                stdout: 'gemini-3.8-flash-high\tGemini 3.8 Flash\n',
                stderr: '',
              );
            },
      );
      final cap = AntigravityProviderCapability(modelsService: service);

      await cap.refreshModelCatalog(providerId: 'antigravity');

      expect(calls, 1);
      expect(service.modelIdsFor(providerId: 'antigravity'), [
        'gemini-3.8-flash',
      ]);
    });
  });

  group('presets', () {
    test('offers the Google account and Gemini API key rows only', () {
      expect(
        AntigravityProviderPresets.all.map((preset) => preset.id).toList(),
        ['antigravity', 'gemini-api-key'],
      );
      final official = AntigravityProviderPresets.all.firstWhere(
        (preset) => preset.id == 'antigravity',
      );
      expect(official.template.isOfficial, isTrue);
      expect(official.template.category, AppProviderCategory.official);
      expect(official.template.defaultModel, 'gemini-3.8-flash');
      expect(
        AntigravityProviderPresets.all
            .map((preset) => preset.template.defaultModel)
            .toSet(),
        {'gemini-3.8-flash'},
      );
      expect(
        official.template.notes.toLowerCase(),
        contains('all antigravity sessions'),
      );
    });
  });

  group('login capability', () {
    test('official rows expose the interactive agy sign-in', () {
      const cap = AntigravityProviderCapability();
      expect(cap, isA<InteractiveCliLoginCapability>());
      expect(cap.loginArguments, isEmpty);

      final official = AntigravityProviderPresets.all.first.template;
      expect(cap.appliesTo(official), isTrue);
      final action = cap.actionsFor(official).single;
      expect(action.kind, ProviderCredentialActionKind.login);
      expect(action.primary, isTrue);
      expect(action.showWhenReady, isTrue);
      expect(cap.hidesApiKeyFields(official), isTrue);

      final officialCategory = AppProviderConfig(
        id: 'google-official',
        cli: AgentId('antigravity'),
        name: 'Google account',
        category: AppProviderCategory.official,
      );
      expect(cap.appliesTo(officialCategory), isTrue);
      expect(cap.hidesApiKeyFields(officialCategory), isTrue);

      final apiKey = official.copyWith(
        id: 'gemini-api-key',
        isOfficial: false,
        config: const {'authMode': 'gemini-api-key'},
      );
      expect(cap.appliesTo(apiKey), isFalse);
      expect(cap.actionsFor(apiKey), isEmpty);
      expect(cap.hidesApiKeyFields(apiKey), isFalse);
    });

    test(
      'a completed login is recorded and other actions are unsupported',
      () async {
        const cap = AntigravityProviderCapability();
        final result = await cap.execute(
          providerId: 'antigravity',
          kind: ProviderCredentialActionKind.login,
        );
        expect(result.ok, isTrue);
        final revoke = await cap.execute(
          providerId: 'antigravity',
          kind: ProviderCredentialActionKind.revoke,
        );
        expect(revoke.ok, isFalse);
      },
    );
  });

  group('effort', () {
    const cap = AntigravityProviderCapability();

    test('keeps every effort picker hidden until thinking_level is wired', () {
      expect(cap.teamPickerPlacement(), EffortPickerPlacement.hidden);
      expect(
        cap.memberPickerPlacement(provider: null),
        EffortPickerPlacement.hidden,
      );
      final provider = AppProviderConfig(
        id: 'antigravity',
        cli: AgentId('antigravity'),
        name: 'Google account',
      );
      expect(
        cap.providerPickerPlacement(provider),
        EffortPickerPlacement.hidden,
      );
      expect(cap.isApplicable(model: 'gemini-3.8-flash'), isFalse);
      expect(cap.effortCandidates(model: 'gemini-3.8-flash'), isEmpty);
      expect(cap.defaultEffort(model: 'gemini-3.8-flash'), '');
    });
  });

  group('session home', () {
    late Directory base;
    late LocalFilesystem catalogFs;
    late InMemoryFilesystem homeFs;
    late HomeStorage storage;
    late ConfigProfileService service;

    setUp(() async {
      base = await Directory.systemTemp.createTemp('antigravity_provider_');
      catalogFs = LocalFilesystem();
      homeFs = InMemoryFilesystem();
      storage = fakeHomeStorage(filesystem: homeFs, appDataRoot: base.path);
      service = ConfigProfileService(
        cliRegistry: AgentCatalog.instance,
        basePath: base.path,
        fs: catalogFs,
        layout: RuntimeLayout(teampilotRoot: base.path, fs: catalogFs),
        storage: storage,
      );
    });

    tearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    String runtimeDir({String? memberId}) {
      final member = memberId?.trim() ?? '';
      final root = p.join(
        base.path,
        'workspace',
        'workspaces',
        'workspace-1',
        'sessions',
        'session-1',
        'runtime',
      );
      return member.isEmpty ? root : p.join(root, member);
    }

    String sessionHome({String? memberId}) =>
        p.join(runtimeDir(memberId: memberId), 'antigravity', 'home');

    String cliSettingsPath({String? memberId}) => p.join(
      sessionHome(memberId: memberId),
      '.gemini',
      'antigravity-cli',
      'settings.json',
    );

    String acpSettingsPath({String? memberId}) => p.join(
      sessionHome(memberId: memberId),
      '.gemini',
      'antigravity-acp',
      'settings.json',
    );

    Future<void> writeProviders(Map<String, Object?> providers) async {
      final path = p.join(
        base.path,
        'providers',
        'antigravity',
        'providers.json',
      );
      await catalogFs.ensureDir(p.dirname(path));
      await catalogFs.atomicWrite(path, jsonEncode({'providers': providers}));
    }

    Future<SessionHomeContribution> materialize({
      TeamMemberConfig? member,
      String? memberId,
    }) {
      final scope = resolveLaunchProfileScope(
        workspaceId: 'workspace-1',
        teamId: 'team-a',
        appSessionId: 'session-1',
        cliTeamName: 'session-1',
      );
      return AntigravityProviderHost(
        storage: storage,
        catalog: createAppProviderRepository(
          linkedCredentialLookup: null,
          basePath: base.path,
          fs: catalogFs,
          storage: storage,
        ),
      ).materializeSessionHome(
        sessionHomeContextFromLaunch(
          ConfigProfileLaunchContext(
            workspaceId: 'workspace-1',
            teamId: 'team-a',
            sessionId: scope.sessionId,
            scope: scope,
            member: member,
            members: [if (member != null) member],
            memberId: memberId,
            workingDirectory: '/workspace/workspace',
            paths: service,
            catalog: service,
          ),
          const AgentId('antigravity'),
        ),
      );
    }

    Future<Map<String, Object?>> readJson(String path) async =>
        (jsonDecode((await catalogFs.readString(path))!))
            as Map<String, Object?>;

    test('official account writes oauth-personal with the model env', () async {
      final contribution = await materialize(
        member: const TeamMemberConfig(
          id: 'm1',
          name: 'Member',
          provider: 'antigravity',
          model: 'gemini-3.8-flash-high',
        ),
      );

      expect(contribution.environment, {
        'AGY_ACP_DEFAULT_MODEL': 'gemini-3.8-flash',
      });
      expect(contribution.environment.containsKey('HOME'), isFalse);
      final cli = await readJson(cliSettingsPath());
      expect(cli['model'], 'gemini-3.8-flash');
      expect(cli.containsKey('modelProvider'), isFalse);
      final acp = await readJson(acpSettingsPath());
      expect(acp['auth'], {'type': 'oauth-personal'});
    });

    test('mixed-mode launch returns the member-scoped HOME hint', () async {
      final contribution = await materialize(
        member: const TeamMemberConfig(
          id: 'm1',
          name: 'Member',
          provider: 'antigravity',
          model: 'gemini-3.8-flash-high',
        ),
        memberId: 'm1',
      );

      final toolDir = p.join(runtimeDir(memberId: 'm1'), 'antigravity');
      expect(contribution.environment['HOME'], toolDir);
      expect(
        contribution.environment['AGY_ACP_DEFAULT_MODEL'],
        'gemini-3.8-flash',
      );
      expect(contribution.environment.containsKey('GEMINI_API_KEY'), isFalse);

      final cli = await readJson(cliSettingsPath(memberId: 'm1'));
      expect(cli['model'], 'gemini-3.8-flash');
      final acp = await readJson(acpSettingsPath(memberId: 'm1'));
      expect(acp['auth'], {'type': 'oauth-personal'});
    });

    test(
      'official category without isOfficial maps to oauth-personal',
      () async {
        await writeProviders({
          'google-official': {
            'id': 'google-official',
            'cli': 'antigravity',
            'name': 'Google account',
            'category': 'official',
            'isOfficial': false,
          },
        });

        final contribution = await materialize(
          member: const TeamMemberConfig(
            id: 'm1',
            name: 'Member',
            provider: 'google-official',
          ),
        );

        expect(contribution.environment, isEmpty);
        final cli = await readJson(cliSettingsPath());
        expect(cli.containsKey('modelProvider'), isFalse);
        final acp = await readJson(acpSettingsPath());
        expect(acp['auth'], {'type': 'oauth-personal'});
      },
    );

    test('Gemini API key maps to gemini-api-key and GEMINI_API_KEY', () async {
      await writeProviders({
        'gemini-api-key': {
          'id': 'gemini-api-key',
          'cli': 'antigravity',
          'name': 'Gemini API key',
          'apiKey': 'sk-secret',
          'baseUrl': 'https://generativelanguage.example.test',
          'defaultModel': 'gemini-3.8-flash-medium',
          'category': 'custom',
          'config': {'authMode': 'gemini-api-key'},
        },
      });

      final contribution = await materialize(
        member: const TeamMemberConfig(
          id: 'm1',
          name: 'Member',
          provider: 'gemini-api-key',
        ),
      );

      expect(contribution.environment, {
        'GEMINI_API_KEY': 'sk-secret',
        'GOOGLE_GEMINI_BASE_URL': 'https://generativelanguage.example.test',
        'AGY_ACP_DEFAULT_MODEL': 'gemini-3.8-flash',
      });
      final cliText = (await catalogFs.readString(cliSettingsPath()))!;
      expect(cliText, isNot(contains('sk-secret')));
      final cli = jsonDecode(cliText) as Map<String, Object?>;
      expect(cli['model'], 'gemini-3.8-flash');
      expect(cli['modelProvider'], 'gemini');
      final acp = await readJson(acpSettingsPath());
      expect(acp['auth'], {'type': 'gemini-api-key'});
    });

    test('ADC maps to agent-platform with project and location env', () async {
      await writeProviders({
        'agent-platform': {
          'id': 'agent-platform',
          'cli': 'antigravity',
          'name': 'Google Cloud ADC',
          'category': 'cloud_provider',
          'config': {
            'authMode': 'agent-platform',
            'project': 'my-project',
            'location': 'europe-west4',
          },
        },
      });

      final contribution = await materialize(
        member: const TeamMemberConfig(
          id: 'm1',
          name: 'Member',
          provider: 'agent-platform',
        ),
      );

      expect(contribution.environment, {
        'AGY_ADC_AUTH': 'true',
        'GOOGLE_CLOUD_PROJECT': 'my-project',
        'GOOGLE_CLOUD_LOCATION': 'europe-west4',
      });
      final acp = await readJson(acpSettingsPath());
      expect(acp['auth'], {'type': 'agent-platform'});
      final cli = await readJson(cliSettingsPath());
      expect(cli.containsKey('modelProvider'), isFalse);
    });

    test('ADC without project/location only enables AGY_ADC_AUTH', () async {
      await writeProviders({
        'adc': {
          'id': 'adc',
          'cli': 'antigravity',
          'name': 'ADC',
          'category': 'cloud_provider',
          'config': {'authMode': 'agent-platform'},
        },
      });

      final contribution = await materialize(
        member: const TeamMemberConfig(
          id: 'm1',
          name: 'Member',
          provider: 'adc',
        ),
      );

      expect(contribution.environment, {'AGY_ADC_AUTH': 'true'});
    });

    test('merges into existing settings without clobbering keys', () async {
      await catalogFs.ensureDir(p.dirname(cliSettingsPath()));
      await catalogFs.ensureDir(p.dirname(acpSettingsPath()));
      await catalogFs.atomicWrite(
        cliSettingsPath(),
        jsonEncode({
          'theme': 'dark',
          'permissions': {
            'allow': ['ls'],
          },
        }),
      );
      await catalogFs.atomicWrite(
        acpSettingsPath(),
        jsonEncode({
          'auth': {'type': 'gemini-api-key', 'extra': 'keep'},
          'telemetry': false,
        }),
      );

      await materialize(
        member: const TeamMemberConfig(
          id: 'm1',
          name: 'Member',
          provider: 'antigravity',
          model: 'gemini-3.7-flash-high',
        ),
      );

      final cli = await readJson(cliSettingsPath());
      expect(cli['model'], 'gemini-3.7-flash');
      expect(cli['theme'], 'dark');
      expect(cli['permissions'], {
        'allow': ['ls'],
      });

      final acp = await readJson(acpSettingsPath());
      expect(acp['auth'], {'type': 'oauth-personal', 'extra': 'keep'});
      expect(acp['telemetry'], isFalse);
    });

    test('switching back to the official row drops modelProvider', () async {
      await writeProviders({
        'antigravity': {
          'id': 'antigravity',
          'cli': 'antigravity',
          'name': 'Google account',
          'isOfficial': true,
          'category': 'official',
          'config': {'authMode': 'oauth-personal'},
        },
        'gemini-api-key': {
          'id': 'gemini-api-key',
          'cli': 'antigravity',
          'name': 'Gemini API key',
          'apiKey': 'sk-secret',
          'config': {'authMode': 'gemini-api-key'},
        },
      });
      await materialize(
        member: const TeamMemberConfig(
          id: 'm1',
          name: 'Member',
          provider: 'gemini-api-key',
        ),
      );
      expect((await readJson(cliSettingsPath()))['modelProvider'], 'gemini');

      await materialize(
        member: const TeamMemberConfig(
          id: 'm1',
          name: 'Member',
          provider: 'antigravity',
        ),
      );
      final cli = await readJson(cliSettingsPath());
      expect(cli.containsKey('modelProvider'), isFalse);
      expect((await readJson(acpSettingsPath()))['auth'], {
        'type': 'oauth-personal',
      });
    });
  });

  group('credential probe', () {
    late Directory base;
    late InMemoryFilesystem homeFs;
    late HomeStorage storage;

    final provider = AppProviderConfig(
      id: 'antigravity',
      cli: const AgentId('antigravity'),
      name: 'Google account',
    );

    setUp(() async {
      base = await Directory.systemTemp.createTemp('antigravity_probe_');
      homeFs = InMemoryFilesystem();
      storage = fakeHomeStorage(filesystem: homeFs, appDataRoot: base.path);
    });

    tearDown(() async {
      if (await base.exists()) await base.delete(recursive: true);
    });

    Future<void> writeToken(String path) async {
      await homeFs.ensureDir(p.dirname(path));
      await homeFs.writeBytes(path, utf8.encode('{}'));
    }

    test('reports missing when neither token exists', () async {
      final probe = await AntigravityProviderHost(
        storage: storage,
      ).probeCredential(provider);
      expect(probe.status, CredentialStatus.missing);
      expect(probe.credentialPath, isEmpty);
    });

    test('reports ready for the persistent sign-in token', () async {
      final token = p.join(
        base.path,
        'cli-login',
        'antigravity',
        'antigravity',
        'home',
        '.gemini',
        'antigravity-acp',
        'acp_token.json',
      );
      await writeToken(token);
      final probe = await AntigravityProviderHost(
        storage: storage,
      ).probeCredential(provider);
      expect(probe.status, CredentialStatus.ready);
      expect(probe.credentialPath, token);
    });

    test('falls back to the bare host ~/.gemini token', () async {
      await writeToken(
        p.join(storage.home, '.gemini', 'antigravity-acp', 'acp_token.json'),
      );
      final probe = await AntigravityProviderHost(
        storage: storage,
      ).probeCredential(provider);
      expect(probe.status, CredentialStatus.ready);
    });
  });
}
