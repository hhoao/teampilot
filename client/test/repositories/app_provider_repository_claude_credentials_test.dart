import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/app_provider_repository.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import '../support/test_runtime_context.dart';
import 'package:teampilot/services/cli/claude/provider/claude_provider_credentials_service.dart';
import 'package:teampilot/services/provider/credential_binding.dart';
import 'package:teampilot/services/storage/home_storage.dart';

import '../support/in_memory_filesystem.dart';

void main() {
  late InMemoryFilesystem fs;
  late AppProviderRepository repository;
  late HomeStorage repoStorage;
  const base = '/data/tp';

  setUp(() {
    fs = InMemoryFilesystem();
    repoStorage = fakeHomeStorage(filesystem: fs, home: '/home/user');
    repository = AppProviderRepository(
      basePath: base,
      fs: fs,
      claudeCredentialsService: ClaudeProviderCredentialsService(
        fs: fs,
        basePath: base,
        resolveHomeDirectory: () => '/home/user',
        storage: repoStorage,
      ),
      storage: repoStorage,
    );
  });

  tearDown(() {
    resetTestHomeStorage();
  });

  test('removes stale claude provider credential dirs on save', () async {
    await fs.ensureDir(
      fs.pathContext.join(base, 'providers', 'claude', 'old-id'),
    );
    await fs.writeString(
      fs.pathContext.join(
        base,
        'providers',
        'claude',
        'old-id',
        '.credentials.json',
      ),
      '{"claudeAiOauth":{"accessToken":"old"}}',
    );
    await fs.writeString(
      fs.pathContext.join(base, 'providers', 'claude', 'providers.json'),
      jsonEncode({
        'providers': {
          'work': {
            'id': 'work',
            'cli': 'claude',
            'name': 'Work',
            'category': 'official',
            'config': {'env': {}},
          },
        },
      }),
    );

    await repository.saveProviders(const AgentId('claude'), [
      const AppProviderConfig(
        id: 'work',
        cli: AgentId('claude'),
        name: 'Work',
        category: AppProviderCategory.official,
        config: {'env': {}},
      ),
    ]);

    expect(
      (await fs.stat(
        fs.pathContext.join(base, 'providers', 'claude', 'old-id'),
      )).exists,
      isFalse,
    );
  });

  test('load probes linked official credentials from global home', () async {
    const home = '/home/user';
    installTestHomeStorage(
      filesystem: fs,
      paths: AppPaths(base),
      home: home,
      cwd: '/tmp',
    );
    await fs.writeString(
      fs.pathContext.join(base, 'providers', 'claude', 'providers.json'),
      jsonEncode({
        'providers': {
          'work': {
            'id': 'work',
            'cli': 'claude',
            'name': 'Work',
            'category': 'official',
            'config': {'env': {}, credentialBindingConfigKey: 'linked'},
            'credentialStatus': 'missing',
          },
        },
      }),
    );
    await fs.writeString(
      fs.pathContext.join(home, '.claude', '.credentials.json'),
      '{"claudeAiOauth":{"accessToken":"work"}}',
    );

    final providers = await repository.loadProviders(const AgentId('claude'));
    expect(providers.single.hasCredentialsReady, isTrue);
    expect(
      fs.symlinks[fs.pathContext.join(
        base,
        'providers',
        'claude',
        'work',
        '.credentials.json',
      )],
      fs.pathContext.join(home, '.claude', '.credentials.json'),
    );
  });

  test(
    'load does not import global credentials unless explicitly requested',
    () async {
      const home = '/home/user';
      installTestHomeStorage(
        filesystem: fs,
        paths: AppPaths(base),
        home: home,
        cwd: '/tmp',
      );
      await fs.writeString(
        fs.pathContext.join(base, 'providers', 'claude', 'providers.json'),
        jsonEncode({
          'providers': {
            'default': {
              'id': 'default',
              'cli': 'claude',
              'name': 'Default',
              'category': 'official',
              'config': {'env': {}, credentialBindingConfigKey: 'isolated'},
              'credentialStatus': 'missing',
            },
          },
        }),
      );
      await fs.writeString(
        fs.pathContext.join(home, '.claude', '.credentials.json'),
        '{"claudeAiOauth":{"accessToken":"global"}}',
      );

      final providers = await repository.loadProviders(const AgentId('claude'));
      expect(providers.single.hasCredentialsReady, isFalse);
      expect(
        (await fs.stat(
          fs.pathContext.join(
            base,
            'providers',
            'claude',
            'default',
            '.credentials.json',
          ),
        )).exists,
        isFalse,
      );
    },
  );

  test(
    'load imports global credentials when importCredentialsFromGlobal is true',
    () async {
      const home = '/home/user';
      installTestHomeStorage(
        filesystem: fs,
        paths: AppPaths(base),
        home: home,
        cwd: '/tmp',
      );
      await fs.writeString(
        fs.pathContext.join(base, 'providers', 'claude', 'providers.json'),
        jsonEncode({
          'providers': {
            'default': {
              'id': 'default',
              'cli': 'claude',
              'name': 'Default',
              'category': 'official',
              'config': {'env': {}, credentialBindingConfigKey: 'linked'},
              'credentialStatus': 'missing',
            },
          },
        }),
      );
      await fs.writeString(
        fs.pathContext.join(home, '.claude', '.credentials.json'),
        '{"claudeAiOauth":{"accessToken":"global"}}',
      );

      final providers = await repository.loadProviders(
        const AgentId('claude'),
        importCredentialsFromGlobal: true,
      );
      expect(providers.single.hasCredentialsReady, isTrue);
      expect(
        fs.symlinks[fs.pathContext.join(
          base,
          'providers',
          'claude',
          'default',
          '.credentials.json',
        )],
        fs.pathContext.join(home, '.claude', '.credentials.json'),
      );
    },
  );

  test(
    'load does not overwrite isolated provider credentials from global',
    () async {
      const home = '/home/user';
      installTestHomeStorage(
        filesystem: fs,
        paths: AppPaths(base),
        home: home,
        cwd: '/tmp',
      );
      await fs.writeString(
        fs.pathContext.join(base, 'providers', 'claude', 'providers.json'),
        jsonEncode({
          'providers': {
            'default': {
              'id': 'default',
              'cli': 'claude',
              'name': 'Default',
              'category': 'official',
              'config': {'env': {}, credentialBindingConfigKey: 'isolated'},
              'credentialStatus': 'ready',
            },
          },
        }),
      );
      await fs.writeString(
        fs.pathContext.join(
          base,
          'providers',
          'claude',
          'default',
          '.credentials.json',
        ),
        '{"claudeAiOauth":{"accessToken":"local"}}',
      );
      await fs.writeString(
        fs.pathContext.join(home, '.claude', '.credentials.json'),
        '{"claudeAiOauth":{"accessToken":"global"}}',
      );

      await repository.loadProviders(const AgentId('claude'));

      final bytes = await fs.readBytes(
        fs.pathContext.join(
          base,
          'providers',
          'claude',
          'default',
          '.credentials.json',
        ),
      );
      expect(bytes, isNotNull);
      expect(String.fromCharCodes(bytes!), contains('local'));
    },
  );
}
