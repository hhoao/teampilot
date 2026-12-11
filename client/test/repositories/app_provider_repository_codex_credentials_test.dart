import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/app_provider_repository.dart';

import '../support/in_memory_filesystem.dart';
import '../support/test_runtime_context.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';
import 'package:teampilot/services/storage/home_storage.dart';

void main() {
  late InMemoryFilesystem fs;
  late AppProviderRepository repository;
  late HomeStorage repoStorage;
  const base = '/data/tp';

  setUp(() {
    fs = InMemoryFilesystem();
    repoStorage = fakeHomeStorage(filesystem: fs, home: '/home/user');
    repository = createAppProviderRepository(
      linkedCredentialLookup: null,
      basePath: base,
      fs: fs,
      storage: repoStorage,
    );
  });

  tearDown(() {
    resetTestHomeStorage();
  });

  test('an API key on the official codex row reads as ready', () async {
    await repository.saveProviders(const AgentId('codex'), [
      const AppProviderConfig(
        id: 'openai-official',
        cli: AgentId('codex'),
        name: 'OpenAI Official',
        category: AppProviderCategory.official,
        isOfficial: true,
        apiKey: 'sk-test',
        config: {'auth': {}, 'configToml': ''},
      ),
    ]);

    final providers = await repository.loadProviders(const AgentId('codex'));

    expect(providers.single.hasCredentialsReady, isTrue);
  });
}
