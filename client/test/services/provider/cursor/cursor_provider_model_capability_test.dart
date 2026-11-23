import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/registry/capabilities/provider_capability.dart';
import 'package:teampilot/services/cli/cursor/provider/cursor_agent_models_service.dart';
import 'package:teampilot/services/cli/cursor/capabilities/provider.dart';

import '../../../support/in_memory_filesystem.dart';

void main() {
  test('cursor capability exposes cached agent models', () async {
    final fs = InMemoryFilesystem();
    final models = CursorAgentModelsService(
      fs: fs,
      basePath: '/data/tp',
      processRunner: (_, _, {environment, workingDirectory}) async {
        throw StateError('process should not run');
      },
      storage: fakeHomeStorage(filesystem: fs),
    );
    final capability = CursorProviderCapability(modelsService: models);

    const provider = AppProviderConfig(
      id: 'cursor-account',
      cli: AgentId('cursor'),
      name: 'Cursor Account',
      category: AppProviderCategory.official,
      isOfficial: true,
    );

    expect(
      capability.pickerMode(provider),
      ProviderModelPickerMode.catalogWithCustomEntry,
    );
    expect(capability, isA<RefreshableProviderModelCapability>());

    await models.writeCacheForTest(
      providerId: 'cursor-account',
      entry: CursorAgentModelsCacheEntry(
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        modelIds: const ['gpt-5.2', 'composer-2.5-fast'],
        defaultModelId: 'composer-2.5-fast',
      ),
    );
    await models.ensureLoaded(providerId: 'cursor-account');

    expect(
      capability.modelCandidates(
        provider: provider,
        providerId: 'cursor-account',
        currentModel: '',
      ),
      ['composer-2.5-fast', 'gpt-5.2'],
    );
    expect(
      capability.defaultModel(provider: provider, providerId: 'cursor-account'),
      'composer-2.5-fast',
    );
  });
}
