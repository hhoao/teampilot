import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  group('provider', () {
    const cap = CodebuddyProviderCapability();

    test('official provider id and presets', () {
      expect(cap.catalogCli, const AgentId('codebuddy'));
      expect(cap.defaultOfficialProviderId, 'codebuddy');
      expect(
        CodebuddyProviderPresets.all.map((p) => p.id),
        containsAll(['codebuddy', 'openai-compatible']),
      );
    });

    test('declared config options follow the cached probe', () async {
      final fs = InMemoryFilesystem();
      final service = CodebuddyModelsService(
        fs: fs,
        basePath: '/app',
        machineHome: '/home/me',
        opener:
            ({
              required executable,
              required configDir,
              required environment,
              required timeout,
            }) async => const CodebuddyModelsSnapshot(
              modelIds: ['hy3'],
              configOptions: [
                CodebuddyConfigOptionSnapshot(
                  id: 'thought_level',
                  name: 'Deep Thinking',
                  type: 'select',
                  category: 'thought_level',
                  currentValue: 'enabled',
                  choices: [
                    CodebuddyConfigChoiceSnapshot(value: 'low', name: 'Low'),
                    CodebuddyConfigChoiceSnapshot(value: 'high', name: 'High'),
                  ],
                ),
                CodebuddyConfigOptionSnapshot(
                  id: 'sandbox',
                  name: 'Sandbox',
                  type: 'boolean',
                  currentBoolean: false,
                ),
              ],
            ),
      );
      final cap = CodebuddyProviderCapability(modelsService: service);

      expect(
        cap.declaredConfigOptions('codebuddy'),
        isNull,
        reason: 'nothing probed yet is unknown, not empty',
      );

      await fs.ensureDir('/app/providers/codebuddy');
      await fs.atomicWrite(
        '/app/providers/codebuddy/codebuddy.auth.json',
        jsonEncode({
          'accessToken': 'tok-1',
          'expiresAt': DateTime.now()
              .add(const Duration(days: 1))
              .millisecondsSinceEpoch,
        }),
      );
      await service.ensureLoaded(providerId: 'codebuddy');

      final declared = cap.declaredConfigOptions('codebuddy');
      expect(declared, isNotNull);
      expect(declared!.map((option) => option.id), [
        'thought_level',
        'sandbox',
      ]);
      expect(declared.first.category, 'thought_level');
      expect(declared.first.choices.map((choice) => choice.value), [
        'low',
        'high',
      ]);
      expect(
        declared.first.defaultValue,
        'high',
        reason: 'deep thinking is the package default for a new session',
      );
      expect(declared.last.isBoolean, isTrue);
      expect(declared.last.currentBoolean, isFalse);
      expect(declared.last.defaultValue, isNull);
      expect(
        declared.last.icon,
        Icons.lock_outline,
        reason: 'sandbox is a custom category, so the package owns its icon',
      );
    });

    test('model candidates come only from the current value', () {
      final models = cap.modelCandidates(
        provider: null,
        providerId: 'codebuddy',
        currentModel: 'custom-model',
      );
      expect(models, ['custom-model']);
    });

    test('official row does not fall back to a static catalog', () {
      const official = AppProviderConfig(
        id: 'codebuddy',
        cli: AgentId('codebuddy'),
        name: 'CodeBuddy',
        category: AppProviderCategory.official,
        isOfficial: true,
      );

      final models = cap.modelCandidates(
        provider: official,
        providerId: 'codebuddy',
        currentModel: '',
      );

      expect(models, isEmpty);
      expect(models, isNot(contains('hy4free')));
      expect(models, isNot(contains('step-5-preview')));
    });

    test('effort levels follow the built-in catalog', () {
      expect(cap.isApplicable(model: 'hy3'), isTrue);
      expect(cap.isApplicable(model: 'deepseek-v4.1-flash'), isTrue);
      expect(cap.isApplicable(model: 'unknown-model'), isFalse);
      expect(cap.effortCandidates(model: 'hy3'), [
        'low',
        'medium',
        'high',
        'xhigh',
      ]);
      expect(cap.effortCandidates(model: 'glm-5.3'), ['low', 'high', 'max']);
      expect(cap.effortCandidates(model: 'hy4free'), ['high']);
      expect(cap.effortCandidates(model: 'unknown-model'), isEmpty);
    });
  });

  group('live model catalog', () {
    late InMemoryFilesystem fs;

    setUp(() async {
      fs = InMemoryFilesystem();
      await fs.ensureDir('/app/providers/codebuddy');
      await fs.atomicWrite(
        '/app/providers/codebuddy/codebuddy.auth.json',
        jsonEncode({
          'accessToken': 'tok-1',
          'expiresAt': DateTime.now()
              .add(const Duration(days: 1))
              .millisecondsSinceEpoch,
        }),
      );
    });

    CodebuddyModelsService serviceWith(CodebuddyModelsSnapshot snapshot) =>
        CodebuddyModelsService(
          fs: fs,
          basePath: '/app',
          machineHome: '/home/me',
          opener:
              ({
                required executable,
                required configDir,
                required environment,
                required timeout,
              }) async => snapshot,
        );

    test('the account catalog replaces the static list', () async {
      final service = serviceWith(
        const CodebuddyModelsSnapshot(
          modelIds: ['hy3', 'glm-5.3'],
          defaultModelId: 'hy3',
          effortOptions: {
            'hy3': ['low', 'high'],
            'glm-5.3': ['low', 'high', 'max'],
          },
        ),
      );
      await service.ensureLoaded(providerId: 'codebuddy');
      final cap = CodebuddyProviderCapability(modelsService: service);

      final models = cap.modelCandidates(
        provider: null,
        providerId: 'codebuddy',
        currentModel: '',
      );

      expect(models, ['glm-5.3', 'hy3']);
      expect(models, isNot(contains('hy4free')));
      expect(cap, isA<RefreshableProviderModelCapability>());
      expect(cap.catalogUpdates, same(service.catalogUpdates));
    });

    test('declares the product defaults for a seat with no selection', () {
      const cap = CodebuddyProviderCapability();

      expect(cap, isA<AcpPreferenceDefaultsCapability>());
      expect(cap.preferredAcpValues, {
        'mode': 'bypassPermissions',
        'thought_level': 'high',
      });
    });

    test('effort levels come from the account metadata', () async {
      final service = serviceWith(
        const CodebuddyModelsSnapshot(
          modelIds: ['hy3', 'glm-5.3'],
          effortOptions: {
            'hy3': ['low', 'high'],
            'glm-5.3': ['low', 'high', 'max'],
          },
        ),
      );
      await service.ensureLoaded(providerId: 'codebuddy');
      final cap = CodebuddyProviderCapability(modelsService: service);

      expect(cap.isApplicable(model: 'glm-5.3'), isTrue);
      expect(cap.effortCandidates(model: 'glm-5.3'), ['low', 'high', 'max']);
      expect(cap.effortCandidates(model: 'hy3'), ['low', 'high']);
      expect(cap.effortCandidates(model: 'hy4free'), isEmpty);
    });

    test('model rows show the account credit multiplier', () async {
      final service = serviceWith(
        const CodebuddyModelsSnapshot(
          modelIds: ['hy3', 'glm-5.3'],
          descriptions: {'glm-5.3': 'Vision'},
          credits: {'hy3': 'x0.00 credits', 'glm-5.3': 'x0.69 credits'},
        ),
      );
      await service.ensureLoaded(providerId: 'codebuddy');
      final cap = CodebuddyProviderCapability(modelsService: service);

      expect(cap, isA<ModelDescriptionCapability>());
      expect(cap, isA<ModelCreditCapability>());
      expect(
        cap.modelDescription(providerId: 'codebuddy', modelId: 'glm-5.3'),
        'Vision',
      );
      expect(
        cap.modelCreditMultiplier(providerId: 'codebuddy', modelId: 'glm-5.3'),
        'x0.69 credits',
      );
      expect(
        cap.modelCreditMultiplier(providerId: 'codebuddy', modelId: 'unknown'),
        isNull,
      );
    });

    test('refreshing the catalog probes the CLI account', () async {
      var calls = 0;
      final service = CodebuddyModelsService(
        fs: fs,
        basePath: '/app',
        machineHome: '/home/me',
        opener:
            ({
              required executable,
              required configDir,
              required environment,
              required timeout,
            }) async {
              calls++;
              return const CodebuddyModelsSnapshot(modelIds: ['hy3']);
            },
      );
      final cap = CodebuddyProviderCapability(modelsService: service);

      await cap.refreshModelCatalog(providerId: 'codebuddy');

      expect(calls, 1);
      expect(service.modelIdsFor(providerId: 'codebuddy'), ['hy3']);
    });

    test('custom endpoints keep their declared models', () async {
      final service = serviceWith(
        const CodebuddyModelsSnapshot(modelIds: ['hy3']),
      );
      await service.ensureLoaded(providerId: 'codebuddy');
      final cap = CodebuddyProviderCapability(modelsService: service);
      final custom = AppProviderConfig(
        id: 'openai-compatible',
        cli: AgentId('codebuddy'),
        name: 'OpenAI-compatible',
        baseUrl: 'https://api.example.com/v1',
        config: {
          'models': {
            'gpt-5': {'model': 'gpt-5'},
          },
        },
      );

      final models = cap.modelCandidates(
        provider: custom,
        providerId: custom.id,
        currentModel: '',
      );

      expect(models, ['gpt-5']);
    });

    test('custom endpoints are never probed', () async {
      final authDir = p.join(
        '/home/me',
        '.local',
        'share',
        'CodeBuddyExtension',
        'Data',
        'Public',
        'auth',
      );
      await fs.ensureDir(authDir);
      await fs.writeString(p.join(authDir, 'Tencent-Cloud.info'), '{}');

      var calls = 0;
      final service = CodebuddyModelsService(
        fs: fs,
        basePath: '/app',
        machineHome: '/home/me',
        opener:
            ({
              required executable,
              required configDir,
              required environment,
              required timeout,
            }) async {
              calls++;
              return const CodebuddyModelsSnapshot(modelIds: ['hy3']);
            },
      );
      final cap = CodebuddyProviderCapability(modelsService: service);
      final custom = AppProviderConfig(
        id: 'openai-compatible',
        cli: AgentId('codebuddy'),
        name: 'OpenAI-compatible',
        baseUrl: 'https://api.example.com/v1',
        config: {
          'models': {
            'gpt-5': {'model': 'gpt-5'},
          },
        },
      );

      await cap.refreshModelCatalog(providerId: custom.id, provider: custom);

      expect(calls, 0);
      expect(service.modelIdsFor(providerId: custom.id), isEmpty);
    });
  });

  test('MCP writes the global mcp.json file name', () {
    expect(CodebuddyMcpCapability.metadataFileName, 'mcp.json');
  });

  group('hooks', () {
    const writer = CodebuddyHookWriter();

    test('claims the Claude-family event set', () {
      expect(writer.nativeEvent(HookEvent.preToolUse), 'PreToolUse');
      expect(writer.nativeEvent(HookEvent.stop), 'Stop');
      expect(writer.nativeEvent(HookEvent.subagentStop), 'SubagentStop');
      expect(writer.supportsEvent(HookEvent.preToolUse), isTrue);
    });
  });

  group('team / terminal defaults', () {
    test('no native team, mixed seats use the ACP gate', () {
      const team = CodebuddyTeamBehavior();
      expect(team.supportsNativeTeam, isFalse);
      expect(team.requiresPtyFallback, isFalse);
      expect(team.doneEventNames, {'Stop', 'StopFailure'});
    });

    test('native commands exist in the CLI command list', () {
      const commands = CodebuddyNativeCommands();
      expect(commands.commands.map((c) => c.name), ['goal', 'compact', 'plan']);
    });
  });

  group('headless', () {
    const cap = CodebuddyHeadlessCapability();

    test('metadata', () {
      expect(cap.executable, 'codebuddy');
      expect(cap.isSupported, isTrue);
      expect(cap.supportsStreaming, isTrue);
      expect(
        cap.buildEnvironment(
          const HeadlessLaunchContext(
            prompt: 'x',
            model: '',
            effort: '',
            configDir: '/cfg',
          ),
        ),
        {'CODEBUDDY_CONFIG_DIR': '/cfg'},
      );
    });

    test('passes -p, model, permission, prompt and stream-json', () {
      final args = _flatten(
        cap.buildHeadlessLaunchArgs(
          const HeadlessLaunchContext(
            prompt: 'hello',
            model: 'hy3',
            effort: 'high',
            configDir: '/cfg',
            stream: true,
          ),
        ),
      );
      expect(args, containsAllInOrder(['-p', '--model', 'hy3', '-y', 'hello']));
      expect(args, containsAllInOrder(['--output-format', 'stream-json']));
    });
  });

  group('auth', () {
    final provider = AppProviderConfig(
      id: 'codebuddy',
      cli: AgentId('codebuddy'),
      name: 'CodeBuddy',
      isOfficial: true,
    );

    test('official rows expose the interactive sign-in action', () {
      const cap = CodebuddyProviderCapability();
      expect(cap, isA<InteractiveCliLoginCapability>());
      expect(cap.appliesTo(provider), isTrue);
      final action = cap.actionsFor(provider).single;
      expect(action.kind, ProviderCredentialActionKind.login);
      expect(action.primary, isTrue);
      expect(action.showWhenReady, isTrue);
      expect(cap.hidesApiKeyFields(provider), isTrue);
    });

    test('custom rows keep API-key form fields and no login action', () {
      const cap = CodebuddyProviderCapability();
      final custom = provider.copyWith(isOfficial: false);
      expect(cap.appliesTo(custom), isFalse);
      expect(cap.actionsFor(custom), isEmpty);
      expect(cap.hidesApiKeyFields(custom), isFalse);
    });

    test(
      'seeds the isolated login trust (regression: unmodifiable map)',
      () async {
        final fs = InMemoryFilesystem();
        final store = CodebuddyAuthStore(
          fs: fs,
          basePath: '/tp',
          pathContext: fs.pathContext,
        );
        await store.ensureLoginWorkspace('codebuddy');

        final settingsPath =
            '${store.loginConfigDir('codebuddy')}/settings.json';
        final first =
            jsonDecode((await fs.readString(settingsPath))!)
                as Map<String, Object?>;
        expect(
          first['trustedDirectories'],
          contains(store.loginWorkspace('codebuddy')),
        );

        await fs.atomicWrite(
          settingsPath,
          jsonEncode({
            'model': 'hy3',
            'trustedDirectories': ['/other'],
          }),
        );
        await store.ensureLoginWorkspace('codebuddy');
        final second =
            jsonDecode((await fs.readString(settingsPath))!)
                as Map<String, Object?>;
        expect(second['model'], 'hy3');
        expect(
          second['trustedDirectories'],
          containsAll(['/other', store.loginWorkspace('codebuddy')]),
        );
      },
    );
  });
}

List<String> _flatten(Iterable<CliLaunchArgContribution> contributions) => [
  for (final contribution in contributions) ...contribution.args,
];
