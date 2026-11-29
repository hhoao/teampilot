import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/remote/local_credential_exporter.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

import '../../support/post_frame_test_harness.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

void main() {
  setUp(() {
    setUpTestAppStorage();
    AgentCatalog.instance.configure(storage: testHomeStorage);
  });

  tearDown(() {
    tearDownTestAppStorage();
  });

  test(
    'exports providers.json and linked credential files from home catalog',
    () async {
      final repo = createAppProviderRepository(
        linkedCredentialLookup: null,
        storage: testHomeStorage,
      );
      await repo.saveProviders(const AgentId('claude'), [
        AppProviderConfig(
          id: 'deepseek',
          cli: AgentId('claude'),
          name: 'deepseek',
          apiKey: 'sk-export',
          baseUrl: 'https://api.example.com',
          defaultModel: 'm1',
        ),
      ]);

      final credSvc = ClaudeProviderCredentialsService(
        fs: testHomeStorage.fs,
        basePath: testHomeStorage.appDataRoot,
        resolveHomeDirectory: () => testHomeStorage.home,
        storage: testHomeStorage,
      );
      final credPath = credSvc.credentialPath('deepseek');
      await testHomeStorage.fs.ensureDir(credSvc.providerDir('deepseek'));
      await testHomeStorage.fs.writeString(credPath, '{"apiKey":"file-only"}');

      final files = await LocalCredentialExporter(
        basePath: testHomeStorage.appDataRoot,
        home: testHomeStorage.home,
        storage: testHomeStorage,
        catalog: repo,
        registry: AgentCatalog.instance,
      ).export(const AgentId('claude'));

      expect(files.any((f) => f.relativePath == 'providers.json'), isTrue);
      expect(
        files.firstWhere((f) => f.relativePath == 'providers.json').content,
        contains('sk-export'),
      );
      expect(
        files.any(
          (f) =>
              f.relativePath ==
              'deepseek/${ClaudeProviderCredentialsService.credentialsFileName}',
        ),
        isTrue,
      );
    },
  );
}
