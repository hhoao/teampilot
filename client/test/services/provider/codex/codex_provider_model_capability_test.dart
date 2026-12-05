import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/provider/api_model_catalog_service.dart';

import '../../../support/in_memory_filesystem.dart';

void main() {
  test('Codex live API ids take precedence for an API-key provider', () async {
    final service = ApiModelCatalogService(
      protocol: ApiModelCatalogProtocol.openAi,
      cacheDirectory: 'codex_models',
      fs: InMemoryFilesystem(),
      basePath: '/data/tp',
      httpClient: MockClient(
        (_) async => http.Response('{"data":[{"id":"live-codex-model"}]}', 200),
      ),
      storage: fakeHomeStorage(),
    );
    const provider = AppProviderConfig(
      id: 'openai-api',
      cli: AgentId('codex'),
      name: 'OpenAI API',
      apiKey: 'secret',
    );
    await service.ensureLoaded(providerId: provider.id, provider: provider);

    final capability = CodexProviderHost(modelsService: service);
    final models = capability.modelCandidates(
      provider: provider,
      providerId: provider.id,
      currentModel: '',
    );

    expect(models, contains('live-codex-model'));
    expect(models, isNot(contains('gpt-5.3-codex')));
  });
}
