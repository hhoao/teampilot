import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/vault_entry.dart';
import 'package:teampilot/repositories/app_provider_repository.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/vault_repository.dart';
import 'package:teampilot/services/provider_usage/managed_provider_secret_store.dart';
import 'package:teampilot/services/vault/encrypted_vault_backend.dart';
import 'package:teampilot/services/vault/keychain_vault_backend.dart';
import 'package:teampilot/services/vault/vault_crypto.dart';
import 'package:teampilot/services/vault/vault_access.dart';
import 'package:teampilot/services/vault/vault_service.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

class _FakeSecureKeyValueStore implements SecureKeyValueStore {
  final values = <String, String>{};

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

ManagedProvider _linkedEntry(AgentId cli, String providerId) => ManagedProvider(
  id: 'm1',
  name: 'M1',
  kind: ManagedProviderKind.apiBalance,
  queryId: 'http-json',
  credentialSource: ManagedProviderLinkedProvider(cli: cli, providerId: providerId),
  endpointConfig: ManagedProviderEndpointConfig(credentialField: 'apiKey'),
);

ManagedProvider _secretEntry() => ManagedProvider(
  id: 'm2',
  name: 'M2',
  kind: ManagedProviderKind.apiBalance,
  queryId: 'http-json',
  credentialSource: ManagedProviderOwnSecret(secretRef: 'managed-provider:m2'),
  endpointConfig: ManagedProviderEndpointConfig(credentialField: 'apiKey'),
);

void main() {
  late InMemoryFilesystem fs;
  late AppProviderRepository repo;

  setUp(() {
    fs = InMemoryFilesystem();
    repo = createAppProviderRepository(
      linkedCredentialLookup: null,
      fs: fs,
      basePath: '/tp',
      storage: fakeHomeStorage(filesystem: fs),
    );
  });

  Future<void> seedProvider(
    AgentId cli,
    String id,
    String apiKey, {
    bool writeKey = true,
  }) async {
    final provider = AppProviderConfig(
      id: id,
      cli: cli,
      name: 'Test',
      category: AppProviderCategory.thirdParty,
      apiKey: writeKey ? apiKey : '',
    );
    await fs.ensureDir('/tp/providers/${cli.value}');
    await fs.writeString(
      '/tp/providers/${cli.value}/providers.json',
      '{"providers":{"$id":${jsonEncode(provider.toJson())}}}',
    );
  }

  test('resolves provider source to the referenced apiKey', () async {
    await seedProvider(const AgentId('claude'), 'deepseek', 'sk-123');
    final resolver = ManagedProviderCredentialResolver(
      ManagedProviderSecretStore(_FakeSecureKeyValueStore()),
      appProviders: repo,
    );
    final scope = await resolver.resolve(
      _linkedEntry(const AgentId('claude'), 'deepseek'),
    );
    expect(scope, isNotNull);
    expect(scope!.valueFor('apiKey'), 'sk-123');
  });

  test('missing provider or empty key resolves to null', () async {
    final resolver = ManagedProviderCredentialResolver(
      ManagedProviderSecretStore(_FakeSecureKeyValueStore()),
      appProviders: repo,
    );
    // No provider row at all.
    expect(
      await resolver.resolve(_linkedEntry(const AgentId('claude'), 'nope')),
      isNull,
    );
    // Provider row exists but key is blank.
    await seedProvider(const AgentId('claude'), 'empty', '', writeKey: false);
    expect(
      await resolver.resolve(_linkedEntry(const AgentId('claude'), 'empty')),
      isNull,
    );
  });

  test('secret sources still resolve through the secret store', () async {
    final kv = _FakeSecureKeyValueStore();
    const ref = 'managed-provider:m2';
    await kv.write('teampilot.managed_provider.v1.$ref.__fields', '["apiKey"]');
    await kv.write('teampilot.managed_provider.v1.$ref.__initialized', '1');
    await kv.write('teampilot.managed_provider.v1.$ref.apiKey', 'sk-secret');
    final resolver = ManagedProviderCredentialResolver(
      ManagedProviderSecretStore(kv),
      appProviders: repo,
    );
    final scope = await resolver.resolve(_secretEntry());
    expect(scope, isNotNull);
    expect(scope!.valueFor('apiKey'), 'sk-secret');
  });

  test(
    'null appProviders repository leaves provider sources unresolved',
    () async {
      final resolver = ManagedProviderCredentialResolver(
        ManagedProviderSecretStore(_FakeSecureKeyValueStore()),
      );
      expect(
        await resolver.resolve(
          _linkedEntry(const AgentId('claude'), 'deepseek'),
        ),
        isNull,
      );
    },
  );

  test('vaultEntryId reads the entry before the legacy store', () async {
    final vault = VaultService(
      keychainBackend: KeychainVaultBackend(_FakeSecureKeyValueStore()),
      encryptedBackend: EncryptedVaultBackend(
        repository: VaultRepository(
          rootDir: '/root/vault',
          fs: InMemoryFilesystem(pathContext: p.Context(style: p.Style.posix)),
        ),
        crypto: const VaultCrypto(
          memoryKiB: 256,
          iterations: 1,
          parallelism: 1,
        ),
      ),
    );
    await vault.initialize();
    await vault.upsert(
      const VaultEntry(
        id: 'v1',
        type: VaultEntryType.apiKey,
        title: 'Usage',
        fields: {'apiKey': 'from-vault'},
      ),
    );
    final store = ManagedProviderSecretStore(_FakeSecureKeyValueStore());
    await store.write('managed-provider:m2', {'apiKey': 'from-store'});
    final resolver = ManagedProviderCredentialResolver(
      store,
      vault: VaultAccess(vault),
    );
    final provider = _secretEntry().copyWith(
      credentialSource: const ManagedProviderOwnSecret(
        secretRef: 'managed-provider:m2',
        vaultEntryId: 'v1',
      ),
    );

    final scope = await resolver.resolve(provider);
    expect(scope?.valueFor('apiKey'), 'from-vault');
  });
}
