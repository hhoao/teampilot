import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/provider/agent_oauth_authority_adapter.dart';
import 'package:teampilot/services/provider/oauth_credential_authority.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:toml/toml.dart';

import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

const _configDir = '/runtime/grok';

String _authJson({
  String key = 'provider',
  String refreshToken = 'rt',
  String expiresAt = '2026-11-14T11:30:00Z',
}) => jsonEncode({
  'https://auth.x.ai::b1a00492-073a-47ea-816f-4c329264a828': {
    'key': key,
    'refresh_token': refreshToken,
    'expires_at': expiresAt,
    'auth_mode': 'Oidc',
  },
});

final class _TestRefresher implements CredentialRefresher {
  @override
  Future<CredentialRefreshOutcome> refresh(String refreshToken) async =>
      RefreshSucceeded(
        accessToken: 'refreshed',
        refreshToken: 'rt-next',
        expiresAt: DateTime.utc(2026, 11, 14, 11, 30, 0),
      );
}

final class _TransientRefresher implements CredentialRefresher {
  @override
  Future<CredentialRefreshOutcome> refresh(String refreshToken) async =>
      throw const CredentialTransientException('SECRET_INTERNAL');
}

void main() {
  group('provisioning', () {
    late InMemoryFilesystem fs;
    late HomeStorage storage;
    late OAuthCredentialAuthority authority;
    late GrokHeadlessCapability cap;

    setUp(() {
      fs = InMemoryFilesystem();
      storage = fakeHomeStorage(filesystem: fs);
      authority = OAuthCredentialAuthority(
        fs: fs,
        basePath: '/tp',
        cliNamespace: 'grok',
        refresher: _TestRefresher(),
        now: () => DateTime.utc(2026, 11, 14, 11, 0, 0),
      );
      cap = GrokHeadlessCapability(
        storage: storage,
        providerCatalog: createAppProviderRepository(
          linkedCredentialLookup: null,
          basePath: storage.paths.basePath,
          fs: storage.fs,
          storage: storage,
        ),
        authority: AgentOAuthAuthorityAdapter(authority),
      );
    });

    Future<void> seedAuthority() =>
        authority.importFromLogin('xai', utf8.encode(_authJson()));

    HeadlessLaunchContext provisionCtx({
      String providerId = 'xai',
      AppProviderConfig? provider,
      String model = '',
    }) => HeadlessLaunchContext(
      provider: provider,
      providerId: providerId,
      model: model,
      effort: '',
      configDir: _configDir,
    );

    Future<Map<String, Object?>> readConfig() async => TomlDocument.parse(
      (await fs.readString('$_configDir/config.toml'))!,
    ).toMap();

    Future<Map<String, Object?>> readSessionScope() async {
      final raw = await fs.readString('$_configDir/auth.json');
      expect(raw, isNotNull);
      final auth = jsonDecode(raw!) as Map<String, Object?>;
      return auth.values.single as Map<String, Object?>;
    }

    test(
      'writes the default model and an access-token-only auth.json',
      () async {
        await seedAuthority();
        const provider = AppProviderConfig(
          id: 'xai',
          cli: AgentId('grok'),
          name: 'xAI',
          isOfficial: true,
          defaultModel: 'grok-4.6',
        );
        await fs.ensureDir(_configDir);
        await fs.atomicWrite(
          '$_configDir/config.toml',
          '[telemetry]\nenabled = false\n',
        );

        final result = await cap.provision(
          provisionCtx(provider: provider, model: 'grok-4.5'),
        );

        expect(result.status, HeadlessProvisionStatus.ready);
        expect(result.warnings, isEmpty);
        expect(result.extraEnvironment, isEmpty);
        final config = await readConfig();
        expect((config['models'] as Map)['default'], 'grok-4.5');
        expect((config['telemetry'] as Map)['enabled'], isFalse);
        final compat = config['compat'] as Map;
        expect((compat['claude'] as Map)['mcps'], isFalse);
        expect((compat['cursor'] as Map)['hooks'], isFalse);

        final scope = await readSessionScope();
        expect(scope['key'], 'provider');
        expect(scope['auth_mode'], 'Oidc');
        expect(scope, isNot(contains('refresh_token')));
        expect(
          await fs.readString('$_configDir/auth.json'),
          isNot(contains('refresh_token')),
        );
      },
    );

    test(
      'migrates the pre-Authority provider auth.json on the first run',
      () async {
        await fs.ensureDir('/tp/providers/grok/xai');
        await fs.atomicWrite('/tp/providers/grok/xai/auth.json', _authJson());

        final result = await cap.provision(provisionCtx());

        expect(result.status, HeadlessProvisionStatus.ready);
        expect(result.warnings, isEmpty);
        expect((await readSessionScope())['key'], 'provider');
        expect(
          await fs.readString('/tp/providers/grok/xai/auth.json'),
          isNull,
          reason: 'migration must delete the legacy RT copy',
        );
      },
    );

    test('an API key becomes XAI_API_KEY and skips auth.json', () async {
      const provider = AppProviderConfig(
        id: 'xai',
        cli: AgentId('grok'),
        name: 'xAI',
        isOfficial: true,
        defaultModel: 'grok-4.6',
        apiKey: 'xai-key',
      );

      final result = await cap.provision(provisionCtx(provider: provider));

      expect(result.status, HeadlessProvisionStatus.ready);
      expect(result.extraEnvironment, {'XAI_API_KEY': 'xai-key'});
      expect((await fs.stat('$_configDir/auth.json')).exists, isFalse);
      expect((await readConfig())['models'], {'default': 'grok-4.6'});
    });

    test(
      'missing auth without an API key reports credentialsMissing',
      () async {
        final result = await cap.provision(provisionCtx());

        expect(result.status, HeadlessProvisionStatus.credentialsMissing);
        expect(result.warnings, isEmpty);
        expect(result.extraEnvironment, isEmpty);
        expect((await fs.stat('$_configDir/auth.json')).exists, isFalse);
      },
    );
  });

  test(
    'no provider row still provisions from the authority credential',
    () async {
      final fs = InMemoryFilesystem();
      final storage = fakeHomeStorage(filesystem: fs);
      final authority = OAuthCredentialAuthority(
        fs: fs,
        basePath: '/tp',
        cliNamespace: 'grok',
        refresher: _TestRefresher(),
        now: () => DateTime.utc(2026, 11, 14, 11, 0, 0),
      );
      await authority.importFromLogin('xai', utf8.encode(_authJson()));
      final cap = GrokHeadlessCapability(
        storage: storage,
        providerCatalog: createAppProviderRepository(
          linkedCredentialLookup: null,
          basePath: storage.paths.basePath,
          fs: storage.fs,
          storage: storage,
        ),
        authority: AgentOAuthAuthorityAdapter(authority),
      );

      final result = await cap.provision(
        const HeadlessLaunchContext(
          provider: null,
          providerId: 'xai',
          model: '',
          effort: '',
          configDir: _configDir,
        ),
      );

      expect(result.status, HeadlessProvisionStatus.ready);
      final auth =
          jsonDecode((await fs.readString('$_configDir/auth.json'))!)
              as Map<String, Object?>;
      final scope = auth.values.single as Map<String, Object?>;
      expect(scope['key'], 'provider');
      expect(scope, isNot(contains('refresh_token')));
    },
  );

  test(
    'a transient refresh failure reports unavailable without leaking the cause',
    () async {
      final fs = InMemoryFilesystem();
      final storage = fakeHomeStorage(filesystem: fs);
      final authority = OAuthCredentialAuthority(
        fs: fs,
        basePath: '/tp',
        cliNamespace: 'grok',
        refresher: _TransientRefresher(),
        now: () => DateTime.utc(2026, 11, 14, 11, 0, 0),
      );
      await authority.importFromLogin(
        'xai',
        utf8.encode(_authJson(expiresAt: '2026-11-14T10:00:00Z')),
      );
      final cap = GrokHeadlessCapability(
        storage: storage,
        providerCatalog: createAppProviderRepository(
          linkedCredentialLookup: null,
          basePath: storage.paths.basePath,
          fs: storage.fs,
          storage: storage,
        ),
        authority: AgentOAuthAuthorityAdapter(authority),
      );

      final result = await cap.provision(
        const HeadlessLaunchContext(
          provider: null,
          providerId: 'xai',
          model: '',
          effort: '',
          configDir: _configDir,
        ),
      );

      expect(result.status, HeadlessProvisionStatus.unavailable);
      expect(result.warnings, isEmpty);
    },
  );
}
