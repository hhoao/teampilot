import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

import '../../../../support/in_memory_filesystem.dart';

const _apiJson = '''
{"opencode": {"models": {"live-model-a": {}, "live-model-b": {}}}}
''';

void main() {
  test('uses live catalog when service loaded', () async {
    final fs = InMemoryFilesystem();
    final service = OpencodeModelsService(
      fs: fs,
      basePath: '/data/tp',
      httpClient: MockClient((request) async => http.Response(_apiJson, 200)),
      storage: fakeHomeStorage(filesystem: fs),
    );
    await service.ensureLoaded();

    // service is a runtime value, so the capability cannot be const here.
    final capability = OpencodeProviderHost(modelsService: service);
    final models = capability.modelCandidates(
      provider: null,
      providerId: 'opencode',
      currentModel: '',
    );
    expect(models, containsAll(['live-model-a', 'live-model-b']));
  });

  test('returns no built-in ids without a live catalog', () {
    final capability = OpencodeProviderCapability();
    final models = capability.modelCandidates(
      provider: null,
      providerId: 'opencode',
      currentModel: '',
    );
    expect(models, isEmpty);
  });

  test('is refreshable and exposes picker mode', () {
    final capability = OpencodeProviderCapability();
    expect(capability, isA<RefreshableProviderModelCapability>());
    expect(
      capability.pickerMode(
        const AppProviderConfig(
          id: 'opencode',
          cli: AgentId('opencode'),
          name: 'OpenCode',
        ),
      ),
      ProviderModelPickerMode.catalogWithCustomEntry,
    );
  });

  test('without a subscription the picker stays one flat level', () {
    final capability = OpencodeProviderCapability();
    const zen = AppProviderConfig(
      id: 'opencode',
      cli: AgentId('opencode'),
      name: 'OpenCode',
    );
    expect(capability.modelGroups(provider: zen, currentModel: ''), isEmpty);
  });
}
