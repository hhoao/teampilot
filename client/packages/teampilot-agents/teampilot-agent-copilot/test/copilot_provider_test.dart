import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/provider/copilot_provider.dart';
import 'package:teampilot_agent_copilot/src/provider/copilot_settings.dart';
import 'package:teampilot_agent_copilot/src/provider_presets.dart';
import 'package:teampilot_common/agent_id.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  test('effort accepts the five Copilot levels only', () {
    expect(copilotEffortLevels, ['low', 'medium', 'high', 'xhigh', 'max']);
    expect(copilotEffort(' HIGH '), 'high');
    expect(copilotEffort('turbo'), '');
  });

  test('settings.json omits empty model and effort', () {
    expect(copilotSettingsDocument(model: ' gpt-5.3-codex ', effort: 'max'), {
      'model': 'gpt-5.3-codex',
      'effortLevel': 'max',
    });
    expect(copilotSettingsDocument(model: ' ', effort: 'nope'), isEmpty);
  });

  test('BYOK document requires a key and base URL', () {
    const official = AppProviderConfig(
      id: 'github',
      cli: AgentId('copilot'),
      name: 'GitHub Copilot',
      isOfficial: true,
      apiKey: 'secret',
      baseUrl: 'https://example.test',
    );
    expect(copilotByokDocument(official), isNull);
    const incomplete = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
    );
    expect(copilotByokDocument(incomplete), isNull);
    const custom = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
      baseUrl: 'https://api.openai.com/v1',
      config: {
        'models': {
          'gpt-4.1': {'model': 'gpt-4.1'},
        },
      },
    );
    expect(copilotByokDocument(custom), {
      'providers': [
        {
          'name': 'teampilot',
          'type': 'openai',
          'baseUrl': 'https://api.openai.com/v1',
          'apiKey': 'secret',
        },
      ],
      'models': [
        {'id': 'gpt-4.1', 'provider': 'teampilot'},
      ],
    });
  });

  test('launch model prefixes teampilot/ for BYOK only', () {
    const custom = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
      baseUrl: 'https://api.openai.com/v1',
      config: {
        'models': {
          'gpt-4.1': {'model': 'gpt-4.1'},
        },
      },
    );
    expect(
      copilotLaunchModel(model: 'gpt-4.1', provider: custom),
      'teampilot/gpt-4.1',
    );
    expect(
      copilotLaunchModel(model: 'teampilot/gpt-4.1', provider: custom),
      'teampilot/gpt-4.1',
    );
    expect(
      copilotLaunchModel(model: 'gpt-5.3-codex', provider: null),
      'gpt-5.3-codex',
    );
  });

  test('presets are github and openai-compatible', () {
    expect(CopilotProviderPresets.all.map((preset) => preset.id), [
      'github',
      'openai-compatible',
    ]);
    final github = CopilotProviderPresets.byId('github')!;
    expect(github.template.isOfficial, isTrue);
    expect(github.template.cli, const AgentId('copilot'));
    expect(github.template.apiKey, isEmpty);
    final custom = CopilotProviderPresets.byId('openai-compatible')!;
    expect(custom.template.isOfficial, isFalse);
    expect(custom.template.baseUrl, 'https://api.openai.com/v1');
    expect(custom.template.apiKeyField, 'api_key');
    expect(CopilotProviderPresets.byId('missing'), isNull);
  });

  test('provider capability is the static catalog and binding', () {
    const cap = CopilotProviderCapability();
    expect(cap, isA<SessionHomeMaterializer>());
    expect(cap, isA<ManagedProviderCliBindingCapability>());
    expect(cap.catalogCli, const AgentId('copilot'));
    expect(cap.defaultOfficialProviderId, 'github');
    expect(cap.sharedRowId, isNull);
    expect(cap.supportsModelTiers, isFalse);
    expect(cap.hasModelPanel, isFalse);
    expect(cap.supportsDelegate, isFalse);
    expect(cap.supportsOAuthCredentials, isFalse);
    expect(
      cap.pickerMode(CopilotProviderPresets.byId('github')!.template),
      ProviderModelPickerMode.catalogWithCustomEntry,
    );
    expect(
      cap.catalogSources.single.modelsFor(provider: null, providerId: 'github'),
      isEmpty,
    );
    final row = cap.rowTemplate(
      managedProviderId: 'row-1',
      managedProviderName: 'Work',
    );
    expect(row.id, 'row-1');
    expect(row.isOfficial, isTrue);
    expect(row.name, contains('Work'));
  });

  test(
    'official or incomplete provider clears BYOK file and omitted settings keys',
    () async {
      const official = AppProviderConfig(
        id: 'github',
        cli: AgentId('copilot'),
        name: 'GitHub Copilot',
        isOfficial: true,
      );
      const incomplete = AppProviderConfig(
        id: 'openai-compatible',
        cli: AgentId('copilot'),
        name: 'OpenAI-compatible',
        apiKey: 'secret',
      );
      for (final provider in [official, incomplete]) {
        final fs = InMemoryFilesystem();
        final layout = RuntimeLayout(teampilotRoot: '/tp', fs: fs);
        final paths = _SessionHomeStub(fs: fs, layout: layout);
        final configDir = paths.sessionToolDir('ws', 's1', 'copilot');
        await fs.ensureDir(configDir);
        final providersPath = paths.joinWork(configDir, 'providers.json');
        final settingsPath = paths.joinWork(configDir, 'settings.json');
        await paths.writeSettingsFile(
          providersPath,
          copilotByokDocument(
            const AppProviderConfig(
              id: 'openai-compatible',
              cli: AgentId('copilot'),
              name: 'OpenAI-compatible',
              apiKey: 'secret',
              baseUrl: 'https://api.openai.com/v1',
              config: {
                'models': {
                  'gpt-4.1': {'model': 'gpt-4.1'},
                },
              },
            ),
          )!,
          tool: 'copilot',
        );
        await paths.writeSettingsFile(settingsPath, {
          'model': 'teampilot/gpt-4.1',
          'effortLevel': 'max',
          'keep': true,
        }, tool: 'copilot');

        final contribution =
            await CopilotProviderCapability(
              catalog: _Catalog(provider),
            ).materializeSessionHome(
              SessionHomeContext(
                workspaceId: 'ws',
                teamId: 'team',
                sessionId: 's1',
                scope: const LaunchProfileScope(
                  workspaceId: 'ws',
                  teamId: 'team',
                  sessionId: 's1',
                  cliTeamName: 'team',
                ),
                tool: const AgentId('copilot'),
                paths: paths,
                catalog: paths,
                members: [
                  TeamMemberConfig(
                    id: 'm1',
                    name: 'Member',
                    provider: provider.id,
                  ),
                ],
                member: TeamMemberConfig(
                  id: 'm1',
                  name: 'Member',
                  provider: provider.id,
                ),
              ),
            );

        expect(jsonDecode((await fs.readString(providersPath))!), {
          'providers': [],
          'models': [],
        });
        expect(jsonDecode((await fs.readString(settingsPath))!), {
          'keep': true,
        });
        expect(
          contribution.environment.containsKey('COPILOT_PROVIDERS_CONFIG'),
          isFalse,
        );
        expect(contribution.environment['COPILOT_HOME'], configDir);
        expect(contribution.environment.containsKey('COPILOT_MODEL'), isFalse);
      }
    },
  );
}

final class _Catalog implements AppProviderCatalog {
  _Catalog(this.provider);

  final AppProviderConfig provider;

  @override
  Future<AppProviderConfig?> findById(AgentId cli, String providerId) async =>
      provider.id == providerId ? provider : null;

  @override
  Future<List<AppProviderConfig>> loadProviders(AgentId cli) async => [
    provider,
  ];

  @override
  Future<void> saveProviders(
    AgentId cli,
    List<AppProviderConfig> providers,
  ) async {}
}

final class _SessionHomeStub implements SessionHomeDelegate {
  _SessionHomeStub({required this.fs, required this.layout});

  @override
  final AgentWritableFileSystem fs;

  @override
  final RuntimeLayout layout;

  @override
  String get basePath => layout.teampilotRoot;

  @override
  String get home => '/home/user';

  @override
  p.Context get pathContext => fs.pathContext;

  @override
  String sessionToolDir(
    String workspaceId,
    String sessionId,
    String tool, {
    String? memberId,
  }) => layout.sessionRuntimeToolDir(
    workspaceId,
    sessionId,
    tool,
    memberId: memberId,
  );

  @override
  Future<Map<String, Object?>> readMetadataFile(
    String path,
    Map<String, Object?> defaults,
  ) async => Map<String, Object?>.from(defaults);

  @override
  Future<void> writeJsonIfChanged(
    String path,
    Map<String, Object?> value,
  ) async {}

  @override
  Future<Map<String, Object?>> metadataWithTrustedProjects({
    required String metadataPath,
    required Map<String, Object?> defaultMetadata,
    required Map<String, Object?> defaultProjectConfig,
    required Iterable<String> directories,
  }) async => defaultMetadata;

  @override
  Future<bool> trustedProjectsAlreadyCurrent(
    String metadataPath,
    Iterable<String> directories, {
    required Map<String, Object?> defaultMetadata,
  }) async => false;

  @override
  Future<Map<String, Object?>> readSettingsFile(String path) async {
    final raw = await fs.readString(path);
    if (raw == null || raw.trim().isEmpty) return <String, Object?>{};
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
    return <String, Object?>{};
  }

  @override
  Future<void> writeSettingsFile(
    String path,
    Map<String, Object?> settings, {
    String? memberToolDir,
    required String tool,
    String? teamId,
    String? workspaceId,
  }) async {
    await fs.atomicWrite(path, jsonEncode(settings));
  }

  @override
  Future<Map<String, Object?>> applyExtensionSettings(
    Map<String, Object?> settings,
    String? memberToolDir, {
    required String tool,
    String? teamId,
    String? workspaceId,
  }) async => settings;

  @override
  Future<List<ExtensionSettingsHook>> extensionSettingsHooks(
    String? memberToolDir, {
    required String tool,
    String? teamId,
    String? workspaceId,
  }) async => const [];

  @override
  Future<Map<String, Object?>> maybeApplyTeamLeadHooks(
    Map<String, Object?> settings,
    TeamMemberConfig member,
    String memberToolDir, {
    required bool forceTeamLeadDelegateMode,
  }) async => settings;

  @override
  Future<String?> resolveTeamLeadDelegateHookCommand(
    TeamMemberConfig member,
    String memberToolDir, {
    required bool forceTeamLeadDelegateMode,
  }) async => null;

  @override
  Future<String?> resolveTeamLeadSelfHookCommand(
    TeamMemberConfig member,
    String memberToolDir,
  ) async => null;

  @override
  HostExecutionEnvironment hostEnvironmentForProvision() =>
      HostExecutionEnvironment.resolve(isWindowsHost: false);
}
