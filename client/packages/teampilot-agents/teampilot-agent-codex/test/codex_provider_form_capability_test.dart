import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
import 'package:teampilot_common/agent_id.dart';

import 'support/fake_api_model_catalog.dart';
import 'support/in_memory_filesystem.dart';

void main() {
  test(
    'Codex OAuth provider uses the CLI catalog without a network request',
    () async {
      final service = FakeApiModelCatalog();
      var cliCalls = 0;
      final cliService = CodexModelsService(
        fs: InMemoryFilesystem(),
        basePath: '/data/tp',
        executable: 'codex',
        processRunner:
            (executable, arguments, {environment, workingDirectory}) async {
              cliCalls++;
              return const CodexModelsProcessResult(
                exitCode: 0,
                stdout:
                    '{"models":['
                    '{"slug":"gpt-6-astra","visibility":"list"}'
                    ']}',
                stderr: '',
              );
            },
      );
      const provider = AppProviderConfig(
        id: 'openai-official',
        cli: AgentId('codex'),
        name: 'OpenAI Official',
        category: AppProviderCategory.official,
        isOfficial: true,
      );
      final capability = CodexProviderHost(
        modelsService: service,
        cliModelsService: cliService,
      );

      await capability.refreshModelCatalog(
        providerId: provider.id,
        provider: provider,
      );

      final models = capability.modelCandidates(
        provider: provider,
        providerId: provider.id,
        currentModel: '',
      );

      expect(models, contains('gpt-6-astra'));
      expect(models, isNot(contains('gpt-5.3-codex')));
      expect(service.ensureLoadedCalls, 0);
      expect(cliCalls, 1);
    },
  );

  test('Codex capability is refreshable', () {
    expect(
      CodexProviderCapability(),
      isA<RefreshableProviderModelCapability>(),
    );
  });

  test('official Codex row offers both sign-in and an API key', () {
    const capability = CodexProviderCapability();
    const official = AppProviderConfig(
      id: 'openai-official',
      cli: AgentId('codex'),
      name: 'OpenAI Official',
      category: AppProviderCategory.official,
      isOfficial: true,
    );

    // Login stays available (appliesTo) while the key field is no longer
    // hidden, so the form can render its auth-method switch.
    expect(capability.appliesTo(official), isTrue);
    expect(capability.hidesApiKeyFields(official), isFalse);
  });

  test('third-party Codex row keeps the standalone API key field', () {
    const capability = CodexProviderCapability();
    const thirdParty = AppProviderConfig(
      id: 'custom',
      cli: AgentId('codex'),
      name: 'Custom',
      category: AppProviderCategory.thirdParty,
      isOfficial: false,
    );

    expect(capability.appliesTo(thirdParty), isFalse);
    expect(capability.hidesApiKeyFields(thirdParty), isFalse);
  });
}
