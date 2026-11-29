import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/teampilot_agents_bundle.dart'
    show builtInAgentIds;
import 'package:teampilot/models/managed_provider.dart';
import 'package:teampilot/repositories/app_provider_repository.dart';
import 'package:teampilot/repositories/managed_provider_repository.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/repositories/vault_repository.dart';
import 'package:teampilot/services/github/github_credentials_store.dart';
import 'package:teampilot/services/provider_usage/managed_provider_secret_store.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/vault/credential_capture.dart';
import 'package:teampilot/services/vault/encrypted_vault_backend.dart';
import 'package:teampilot/services/vault/keychain_vault_backend.dart';
import 'package:teampilot/services/vault/legacy_import.dart';
import 'package:teampilot/services/vault/vault_crypto.dart';
import 'package:teampilot/services/vault/vault_service.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

class _FakeStore implements SecureKeyValueStore {
  final values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _Harness {
  _Harness(this.fs, this.storage, this.vault, this.capture, this.keyStore);

  final InMemoryFilesystem fs;
  final HomeStorage storage;
  final VaultService vault;
  final VaultCredentialCapture capture;
  final _FakeStore keyStore;
}

Future<_Harness> _harness() async {
  final fs = InMemoryFilesystem(pathContext: p.Context(style: p.Style.posix));
  final storage = fakeHomeStorage(filesystem: fs);
  final keyStore = _FakeStore();
  final vault = VaultService(
    keychainBackend: KeychainVaultBackend(keyStore),
    encryptedBackend: EncryptedVaultBackend(
      repository: VaultRepository(
        rootDir: '/root/vault',
        fs: InMemoryFilesystem(pathContext: p.Context(style: p.Style.posix)),
      ),
      crypto: const VaultCrypto(memoryKiB: 256, iterations: 1, parallelism: 1),
    ),
  );
  await vault.initialize();
  return _Harness(
    fs,
    storage,
    vault,
    VaultCredentialCapture(vault: vault),
    keyStore,
  );
}

/// A second `VaultService` over the same keychain store and encrypted backend,
/// as a retried `buildAppShell` would build.
///
/// [markerWrites] makes a re-run of the import pass observable: re-running is
/// idempotent at the capture level, so only the marker write proves whether the
/// pass actually executed.
class _CountingVault extends VaultService {
  _CountingVault({
    required super.keychainBackend,
    required super.encryptedBackend,
  });

  int markerWrites = 0;

  @override
  Future<void> markLegacyImported(int version) {
    markerWrites++;
    return super.markLegacyImported(version);
  }
}

Future<_CountingVault> _secondService(_Harness h) async {
  final service = _CountingVault(
    keychainBackend: KeychainVaultBackend(h.keyStore),
    encryptedBackend: EncryptedVaultBackend(
      repository: VaultRepository(
        rootDir: '/root/vault',
        fs: InMemoryFilesystem(pathContext: p.Context(style: p.Style.posix)),
      ),
      crypto: const VaultCrypto(memoryKiB: 256, iterations: 1, parallelism: 1),
    ),
  );
  await service.initialize();
  return service;
}

VaultLegacyImportService _importer(
  _Harness h, {
  VaultService? vault,
  VaultCredentialCapture? capture,
  String importKey = 'test-root',
  SshProfileRepository? sshProfiles,
  SshCredentialStore? sshCredentials,
  AppProviderRepository? appProviders,
  ManagedProviderRepository? managedProviders,
  ManagedProviderSecretStore? managedSecrets,
  GithubCredentialsStore? github,
}) => VaultLegacyImportService(
  vault: vault ?? h.vault,
  capture: capture ?? h.capture,
  importKey: importKey,
  sshProfiles: sshProfiles ?? SshProfileRepository(storage: h.storage),
  sshCredentials: sshCredentials ?? InMemorySshCredentialStore(),
  appProviders:
      appProviders ??
      createAppProviderRepository(
        linkedCredentialLookup: null,
        storage: h.storage,
        fs: h.fs,
      ),
  managedProviders:
      managedProviders ??
      ManagedProviderRepository(
        storage: h.storage,
        fs: h.fs,
        configPath: '/tp/managed.json',
        onProvidersDeleted: (_) async {},
      ),
  managedSecrets: managedSecrets ?? ManagedProviderSecretStore(_FakeStore()),
  github: github ?? GithubCredentialsStore(kv: _FakeStore()),
  cliIds: builtInAgentIds,
);

ManagedProviderRepository _managedRepository(_Harness h) =>
    ManagedProviderRepository(
      storage: h.storage,
      fs: h.fs,
      configPath: '/tp/managed.json',
      onProvidersDeleted: (_) async {},
    );

ManagedProvider _managedProvider(String id, {String? ref}) => ManagedProvider(
  id: id,
  name: id,
  kind: ManagedProviderKind.apiBalance,
  adapterId: 'http_json_mapping',
  credentialRef: ref,
);

void main() {
  test('imports every legacy secret once', () async {
    final h = await _harness();
    final sshProfiles = SshProfileRepository(storage: h.storage);
    final sshCredentials = InMemorySshCredentialStore();
    await sshProfiles.save(
      const SshProfile(id: 'p1', name: 'Server', host: 'h', username: 'u'),
    );
    await sshCredentials.savePassword('p1', 'pw');

    final appProviders = createAppProviderRepository(
      linkedCredentialLookup: null,
      storage: h.storage,
      fs: h.fs,
    );
    await appProviders.saveProviders(const AgentId('claude'), [
      AppProviderConfig(
        id: 'openai',
        cli: AgentId('claude'),
        name: 'OpenAI',
        apiKey: 'sk',
      ),
    ]);

    final managedRepo = ManagedProviderRepository(
      storage: h.storage,
      fs: h.fs,
      configPath: '/tp/managed.json',
      onProvidersDeleted: (_) async {},
    );
    final managedSecrets = ManagedProviderSecretStore(_FakeStore());
    await managedRepo.save([
      ManagedProvider(
        id: 'm1',
        name: 'Usage',
        kind: ManagedProviderKind.apiBalance,
        adapterId: 'http_json_mapping',
        credentialRef: 'managed-provider:m1',
      ),
    ]);
    await managedSecrets.write('managed-provider:m1', {'apiKey': 'usage-key'});

    final githubKv = _FakeStore();
    await githubKv.write('teampilot.github.v1.token', 'ghp');
    await githubKv.write('teampilot.github.v1.login', 'me');
    await githubKv.write('teampilot.github.v1.source', 'oauth');
    final github = GithubCredentialsStore(
      kv: githubKv,
      vault: h.vault,
      vaultCapture: h.capture,
      ensureVaultUnlocked: () async => true,
    );

    final importer = _importer(
      h,
      sshProfiles: sshProfiles,
      sshCredentials: sshCredentials,
      appProviders: appProviders,
      managedProviders: managedRepo,
      managedSecrets: managedSecrets,
      github: github,
    );
    await importer.runOnce();

    expect((await sshProfiles.loadAll()).single.vaultEntryId, isNotNull);
    expect(await sshCredentials.loadPassword('p1'), isNull);
    final provider = (await appProviders.loadProviders(
      const AgentId('claude'),
    )).single;
    expect(provider.credentialLink, startsWith('vault:'));
    expect(provider.apiKey, isEmpty);
    final managed = (await managedRepo.load()).single;
    expect(managed.vaultEntryId, isNotNull);
    expect(
      (await managedSecrets.read('managed-provider:m1')).isEmpty,
      isTrue,
      reason: 'the legacy scope is deleted after the reference is persisted',
    );
    expect(
      (await h.vault.list()).any(
        (entry) => entry.extra['ownerKind'] == vaultOwnerKindGithub,
      ),
      isTrue,
    );
    expect(
      await githubKv.read('teampilot.github.v1.token'),
      isNull,
      reason: 'the legacy GitHub token is deleted after the pointer is stored',
    );
    expect(h.vault.legacyImportVersion, 1);

    final before = (await h.vault.list()).length;
    await importer.runOnce();
    expect((await h.vault.list()).length, before, reason: 'idempotent');
  });

  test('runRepair imports a provider saved after the marker', () async {
    final h = await _harness();
    await h.vault.markLegacyImported(1);
    final appProviders = createAppProviderRepository(
      linkedCredentialLookup: null,
      storage: h.storage,
    );
    await appProviders.saveProviders(const AgentId('claude'), [
      const AppProviderConfig(
        id: 'late',
        cli: AgentId('claude'),
        name: 'Late',
        apiKey: 'sk-late',
      ),
    ]);

    final importer = _importer(h, appProviders: appProviders);
    await importer.runRepair();

    final provider = (await appProviders.loadProviders(
      const AgentId('claude'),
    )).single;
    expect(provider.credentialLink, startsWith('vault:'));
    expect(provider.apiKey, isEmpty);
    expect(
      h.vault.legacyImportVersion,
      1,
      reason: 'repair never touches the one-shot marker',
    );
    expect(
      (await h.vault.list()).any(
        (entry) => entry.extra['ownerKind'] == vaultOwnerKindAppProvider,
      ),
      isTrue,
    );
  });

  test('a failed owner keeps its legacy data and blocks the marker', () async {
    final h = await _harness();
    final sshProfiles = SshProfileRepository(storage: h.storage);
    final sshCredentials = InMemorySshCredentialStore();
    await sshProfiles.save(
      const SshProfile(id: 'bad', name: 'Bad', host: 'h', username: 'u'),
    );
    await sshCredentials.savePassword('bad', 'pw');
    final importer = _importer(
      h,
      capture: _FailingSshCapture(h.vault),
      sshProfiles: sshProfiles,
      sshCredentials: sshCredentials,
    );

    await importer.runOnce();
    expect((await sshProfiles.loadAll()).single.vaultEntryId, isNull);
    expect(await sshCredentials.loadPassword('bad'), 'pw');
    expect(h.vault.legacyImportVersion, 0);
  });

  test('one failed SSH profile does not stop the others', () async {
    final h = await _harness();
    final sshProfiles = SshProfileRepository(storage: h.storage);
    final sshCredentials = InMemorySshCredentialStore();
    await sshProfiles.saveAll(const [
      SshProfile(id: 'bad', name: 'Bad', host: 'h', username: 'u'),
      SshProfile(id: 'good', name: 'Good', host: 'h', username: 'u'),
    ]);
    await sshCredentials.savePassword('bad', 'pw-bad');
    await sshCredentials.savePassword('good', 'pw-good');
    final importer = _importer(
      h,
      capture: _FailingSshCapture(h.vault),
      sshProfiles: sshProfiles,
      sshCredentials: sshCredentials,
    );

    await importer.runOnce();
    final profiles = {for (final p in await sshProfiles.loadAll()) p.id: p};
    expect(profiles['bad']!.vaultEntryId, isNull);
    expect(await sshCredentials.loadPassword('bad'), 'pw-bad');
    expect(profiles['good']!.vaultEntryId, isNotNull);
    expect(await sshCredentials.loadPassword('good'), isNull);
    expect(h.vault.legacyImportVersion, 0);
  });

  test(
    'a failed provider capture keeps its key and blocks the marker',
    () async {
      final h = await _harness();
      final appProviders = createAppProviderRepository(
        linkedCredentialLookup: null,
        storage: h.storage,
        fs: h.fs,
      );
      await appProviders.saveProviders(const AgentId('claude'), [
        AppProviderConfig(
          id: 'openai',
          cli: AgentId('claude'),
          name: 'OpenAI',
          apiKey: 'sk',
        ),
      ]);
      final importer = _importer(
        h,
        capture: _FailingProviderCapture(h.vault),
        appProviders: appProviders,
      );

      await importer.runOnce();
      final provider = (await appProviders.loadProviders(
        const AgentId('claude'),
      )).single;
      expect(provider.credentialLink, isEmpty);
      expect(provider.apiKey, 'sk');
      expect(h.vault.legacyImportVersion, 0);
    },
  );

  test('a failed provider save leaves no vault link in the cache', () async {
    final h = await _harness();
    await createAppProviderRepository(
      linkedCredentialLookup: null,
      storage: h.storage,
      fs: h.fs,
    ).saveProviders(const AgentId('claude'), [
      AppProviderConfig(
        id: 'openai',
        cli: AgentId('claude'),
        name: 'OpenAI',
        apiKey: 'sk',
      ),
    ]);
    final appProviders = _FailingSaveAppProviders(storage: h.storage, fs: h.fs);
    final importer = _importer(h, appProviders: appProviders);

    await importer.runOnce();
    final provider = (await appProviders.loadProviders(
      const AgentId('claude'),
    )).single;
    expect(provider.credentialLink, isEmpty);
    expect(provider.apiKey, 'sk');
    expect(h.vault.legacyImportVersion, 0);
  });

  test('a dangling GitHub pointer is repaired from the legacy token', () async {
    final h = await _harness();
    final githubKv = _FakeStore();
    await githubKv.write('teampilot.github.v1.token', 'ghp');
    await githubKv.write('teampilot.github.v1.source', 'pat');
    await githubKv.write('teampilot.github.v1.vault_entry', 'gone');
    final github = GithubCredentialsStore(
      kv: githubKv,
      vault: h.vault,
      vaultCapture: h.capture,
      ensureVaultUnlocked: () async => true,
    );

    await _importer(h, github: github).runOnce();

    final pointer = await github.storedVaultEntryId();
    expect(pointer, isNotNull);
    expect(pointer, isNot('gone'));
    expect(await h.vault.readField(pointer!, 'token'), 'ghp');
    expect(
      await githubKv.read('teampilot.github.v1.token'),
      isNull,
      reason: 'the repaired pointer makes the legacy token redundant',
    );
    expect(h.vault.legacyImportVersion, 1);
  });

  test(
    'a linked SSH profile with an empty keychain keeps its vault secret',
    () async {
      final h = await _harness();
      final sshProfiles = SshProfileRepository(storage: h.storage);
      final sshCredentials = InMemorySshCredentialStore();
      const profile = SshProfile(
        id: 'p1',
        name: 'Server',
        host: 'h',
        username: 'u',
      );
      await sshProfiles.save(profile);
      final captured = await h.capture.captureSsh(
        profile,
        password: 'vault-pw',
      );
      await sshProfiles.save(profile.copyWith(vaultEntryId: captured.entryId));

      await _importer(
        h,
        sshProfiles: sshProfiles,
        sshCredentials: sshCredentials,
      ).runOnce();

      final linked = (await sshProfiles.loadAll()).single;
      expect(linked.vaultEntryId, captured.entryId);
      expect(await h.vault.readField(captured.entryId, 'password'), 'vault-pw');
      expect(await sshCredentials.loadPassword('p1'), isNull);
      expect(h.vault.legacyImportVersion, 1);
    },
  );

  test(
    'a verified SSH link merges a keychain-only relay grant before cleanup',
    () async {
      final h = await _harness();
      final sshProfiles = SshProfileRepository(storage: h.storage);
      final sshCredentials = InMemorySshCredentialStore();
      const profile = SshProfile(
        id: 'p1',
        name: 'Server',
        host: 'h',
        username: 'u',
      );
      await sshProfiles.save(profile);
      final captured = await h.capture.captureSsh(
        profile,
        password: 'vault-pw',
      );
      await sshProfiles.save(profile.copyWith(vaultEntryId: captured.entryId));
      // Paired tunnels write grants through the legacy store even after the
      // profile was linked; the entry does not hold it yet.
      await sshCredentials.saveRelayGrant('p1', 'grant-1');

      await _importer(
        h,
        sshProfiles: sshProfiles,
        sshCredentials: sshCredentials,
      ).runOnce();

      expect(
        await h.vault.readField(captured.entryId, 'relayGrant'),
        'grant-1',
        reason: 'the grant must be merged before the keychain is cleared',
      );
      expect(await sshCredentials.loadRelayGrant('p1'), isNull);
      expect(await sshCredentials.loadPassword('p1'), isNull);
      expect(
        (await sshProfiles.loadAll()).single.vaultEntryId,
        captured.entryId,
      );
      expect(h.vault.legacyImportVersion, 1);
    },
  );

  test(
    'a dangling SSH link is re-captured before the keychain is deleted',
    () async {
      final h = await _harness();
      final sshProfiles = SshProfileRepository(storage: h.storage);
      final sshCredentials = InMemorySshCredentialStore();
      await sshProfiles.save(
        const SshProfile(
          id: 'p1',
          name: 'Server',
          host: 'h',
          username: 'u',
          vaultEntryId: 'gone',
        ),
      );
      await sshCredentials.savePassword('p1', 'pw');

      await _importer(
        h,
        sshProfiles: sshProfiles,
        sshCredentials: sshCredentials,
      ).runOnce();

      final linked = (await sshProfiles.loadAll()).single;
      expect(linked.vaultEntryId, isNotNull);
      expect(linked.vaultEntryId, isNot('gone'));
      expect(await h.vault.readField(linked.vaultEntryId!, 'password'), 'pw');
      expect(await sshCredentials.loadPassword('p1'), isNull);
      expect(h.vault.legacyImportVersion, 1);
    },
  );

  test(
    'a linked SSH entry that lost its secret is refilled from the keychain',
    () async {
      final h = await _harness();
      final sshProfiles = SshProfileRepository(storage: h.storage);
      final sshCredentials = InMemorySshCredentialStore();
      const profile = SshProfile(
        id: 'p1',
        name: 'Server',
        host: 'h',
        username: 'u',
      );
      await sshProfiles.save(profile);
      // An entry with no password: the link is not usable on its own.
      final captured = await h.capture.captureSsh(profile, password: '');
      await sshProfiles.save(profile.copyWith(vaultEntryId: captured.entryId));
      await sshCredentials.savePassword('p1', 'pw');

      await _importer(
        h,
        sshProfiles: sshProfiles,
        sshCredentials: sshCredentials,
      ).runOnce();

      final linked = (await sshProfiles.loadAll()).single;
      expect(linked.vaultEntryId, captured.entryId);
      expect(await h.vault.readField(captured.entryId, 'password'), 'pw');
      expect(await sshCredentials.loadPassword('p1'), isNull);
      expect(h.vault.legacyImportVersion, 1);
    },
  );

  test(
    'two managed providers sharing a ref keep it until both migrate',
    () async {
      final h = await _harness();
      final managedRepo = _managedRepository(h);
      final managedSecrets = ManagedProviderSecretStore(_FakeStore());
      await managedRepo.save([
        _managedProvider('m1', ref: 'shared'),
        _managedProvider('m2', ref: 'shared'),
      ]);
      await managedSecrets.write('shared', {'apiKey': 'shared-key'});

      await _importer(
        h,
        capture: _FailingManagedCapture(h.vault, 'm2'),
        managedProviders: managedRepo,
        managedSecrets: managedSecrets,
      ).runOnce();

      final providers = {for (final p in await managedRepo.load()) p.id: p};
      expect(providers['m1']!.vaultEntryId, isNotNull);
      expect(providers['m2']!.vaultEntryId, isNull);
      expect(
        (await managedSecrets.read('shared')).isEmpty,
        isFalse,
        reason: 'a shared ref must survive while one owner is still unmigrated',
      );
      expect(h.vault.legacyImportVersion, 0);
    },
  );

  test(
    'a linked managed provider releases its legacy ref after the save',
    () async {
      final h = await _harness();
      final managedRepo = _managedRepository(h);
      final managedSecrets = ManagedProviderSecretStore(_FakeStore());
      final provider = _managedProvider('m1', ref: 'shared');
      await managedRepo.save([provider]);
      await managedSecrets.write('shared', {'apiKey': 'shared-key'});
      final captured = await h.capture.captureManaged(provider, {
        'apiKey': 'shared-key',
      });
      await managedRepo.save([
        provider.copyWith(vaultEntryId: captured.entryId),
      ]);

      await _importer(
        h,
        managedProviders: managedRepo,
        managedSecrets: managedSecrets,
      ).runOnce();

      final linked = (await managedRepo.load()).single;
      expect(linked.vaultEntryId, captured.entryId);
      expect((await managedSecrets.read('shared')).isEmpty, isTrue);
      expect(h.vault.legacyImportVersion, 1);
    },
  );

  test('a failure in one category does not stop the others', () async {
    final h = await _harness();
    final sshProfiles = SshProfileRepository(storage: h.storage);
    final sshCredentials = InMemorySshCredentialStore();
    await sshProfiles.save(
      const SshProfile(id: 'bad', name: 'Bad', host: 'h', username: 'u'),
    );
    await sshCredentials.savePassword('bad', 'pw');
    final appProviders = createAppProviderRepository(
      linkedCredentialLookup: null,
      storage: h.storage,
      fs: h.fs,
    );
    await appProviders.saveProviders(const AgentId('claude'), [
      AppProviderConfig(
        id: 'openai',
        cli: AgentId('claude'),
        name: 'OpenAI',
        apiKey: 'sk',
      ),
    ]);

    await _importer(
      h,
      capture: _FailingSshCapture(h.vault),
      sshProfiles: sshProfiles,
      sshCredentials: sshCredentials,
      appProviders: appProviders,
    ).runOnce();

    final provider = (await appProviders.loadProviders(
      const AgentId('claude'),
    )).single;
    expect(provider.credentialLink, startsWith('vault:'));
    expect(provider.apiKey, isEmpty);
    expect(await sshCredentials.loadPassword('bad'), 'pw');
    expect(h.vault.legacyImportVersion, 0);
  });

  test('an unusable managed ref does not block the marker', () async {
    final h = await _harness();
    final managedRepo = _managedRepository(h);
    await managedRepo.save([_managedProvider('m1', ref: 'bad/ref')]);

    await _importer(h, managedProviders: managedRepo).runOnce();

    expect((await managedRepo.load()).single.vaultEntryId, isNull);
    expect(h.vault.legacyImportVersion, 1);
  });

  test('a resolving GitHub pointer clears a stale plaintext token', () async {
    final h = await _harness();
    final githubKv = _FakeStore();
    final github = GithubCredentialsStore(
      kv: githubKv,
      vault: h.vault,
      vaultCapture: h.capture,
      ensureVaultUnlocked: () async => true,
    );
    await github.saveOAuth(token: 'vault-token', login: 'me');
    // Simulate a pass that stored the pointer but failed to delete its copies.
    await githubKv.write('teampilot.github.v1.token', 'stale');
    await githubKv.write('teampilot.github.v1.login', 'stale');
    await githubKv.write('teampilot.github.v1.source', 'pat');
    await githubKv.write('teampilot.hub_publish.v1.github_token', 'stale-hub');

    await _importer(h, github: github).runOnce();

    expect(await githubKv.read('teampilot.github.v1.token'), isNull);
    expect(await githubKv.read('teampilot.github.v1.login'), isNull);
    expect(await githubKv.read('teampilot.github.v1.source'), isNull);
    expect(
      await githubKv.read('teampilot.hub_publish.v1.github_token'),
      isNull,
    );
    expect((await github.readStored())?.token, 'vault-token');
    expect(h.vault.legacyImportVersion, 1);
  });

  test('locked vault is a no-op', () async {
    final h = await _harness();
    final sshProfiles = SshProfileRepository(storage: h.storage);
    final sshCredentials = InMemorySshCredentialStore();
    await sshProfiles.save(
      const SshProfile(id: 'p1', name: 'Server', host: 'h', username: 'u'),
    );
    await sshCredentials.savePassword('p1', 'pw');
    final importer = _importer(
      h,
      vault: _LockedVault(h.vault),
      sshProfiles: sshProfiles,
      sshCredentials: sshCredentials,
    );

    await importer.runOnce();
    expect(await sshCredentials.loadPassword('p1'), 'pw');
    expect((await h.vault.list()), isEmpty);
    expect(h.vault.legacyImportVersion, 0);
  });

  test('concurrent runs of two instances share one pass', () async {
    final h = await _harness();
    final capture = _CountingCapture(h.vault);
    final sshProfiles = SshProfileRepository(storage: h.storage);
    final sshCredentials = InMemorySshCredentialStore();
    await sshProfiles.save(
      const SshProfile(id: 'p1', name: 'Server', host: 'h', username: 'u'),
    );
    await sshCredentials.savePassword('p1', 'pw');
    VaultLegacyImportService importer() => _importer(
      h,
      capture: capture,
      sshProfiles: sshProfiles,
      sshCredentials: sshCredentials,
    );

    // A retried `buildAppShell` builds a second importer over the same
    // app-data root; both must observe the same in-flight pass.
    final first = importer().runOnce();
    final second = importer().runOnce();
    expect(identical(first, second), isTrue);
    await Future.wait([first, second]);
    expect(capture.sshCaptures, 1);
    expect(h.vault.legacyImportVersion, 1);
  });

  test(
    'a second service over the same store sees the marker and no-ops',
    () async {
      final h = await _harness();
      // A retried bootstrap builds a fresh service over the same keychain store;
      // its in-memory document predates the first shell's import pass.
      final secondService = await _secondService(h);
      final capture = _CountingCapture(h.vault);
      final sshProfiles = SshProfileRepository(storage: h.storage);
      final sshCredentials = InMemorySshCredentialStore();
      await sshProfiles.save(
        const SshProfile(id: 'p1', name: 'Server', host: 'h', username: 'u'),
      );
      await sshCredentials.savePassword('p1', 'pw');

      await _importer(
        h,
        capture: capture,
        sshProfiles: sshProfiles,
        sshCredentials: sshCredentials,
      ).runOnce();
      expect(h.vault.legacyImportVersion, 1);
      expect(secondService.legacyImportVersion, 0);

      await _importer(
        h,
        vault: secondService,
        capture: capture,
        sshProfiles: sshProfiles,
        sshCredentials: sshCredentials,
      ).runOnce();

      // Only the refreshed marker prevents a second capture pass.
      expect(capture.sshCaptures, 1);
      expect(secondService.markerWrites, 0);
      expect(secondService.legacyImportVersion, 1);
    },
  );
}

class _CountingCapture extends VaultCredentialCapture {
  _CountingCapture(VaultService vault) : super(vault: vault);

  int sshCaptures = 0;

  @override
  Future<VaultCaptureResult> captureSsh(
    SshProfile profile, {
    String? password,
    String? privateKey,
    String? passphrase,
    String? relayGrant,
  }) async {
    sshCaptures++;
    // Long enough that a second pass would overlap this one.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return super.captureSsh(
      profile,
      password: password,
      privateKey: privateKey,
      passphrase: passphrase,
      relayGrant: relayGrant,
    );
  }
}

class _FailingSshCapture extends VaultCredentialCapture {
  _FailingSshCapture(VaultService vault) : super(vault: vault);

  @override
  Future<VaultCaptureResult> captureSsh(
    SshProfile profile, {
    String? password,
    String? privateKey,
    String? passphrase,
    String? relayGrant,
  }) async {
    if (profile.id == 'bad') {
      throw const VaultCaptureException('injected');
    }
    return super.captureSsh(
      profile,
      password: password,
      privateKey: privateKey,
      passphrase: passphrase,
      relayGrant: relayGrant,
    );
  }
}

class _FailingManagedCapture extends VaultCredentialCapture {
  _FailingManagedCapture(VaultService vault, this.failingId)
    : super(vault: vault);

  final String failingId;

  @override
  Future<VaultCaptureResult> captureManaged(
    ManagedProvider provider,
    Map<String, String> values,
  ) async {
    if (provider.id == failingId) {
      throw const VaultCaptureException('injected');
    }
    return super.captureManaged(provider, values);
  }
}

class _FailingSaveAppProviders extends AppProviderRepository {
  _FailingSaveAppProviders({required super.storage, super.fs})
    : super(
        persistenceResolver: const NoopProviderPersistenceStrategyResolver(),
        linkedCredentialLookup: null,
      );

  @override
  Future<void> saveProviders(
    AgentId cli,
    List<AppProviderConfig> providers,
  ) async {
    throw StateError('injected');
  }
}

class _FailingProviderCapture extends VaultCredentialCapture {
  _FailingProviderCapture(VaultService vault) : super(vault: vault);

  @override
  Future<VaultCaptureResult> captureProvider(
    AppProviderConfig provider, {
    String? apiKey,
  }) async {
    if (provider.id == 'openai') {
      throw const VaultCaptureException('injected');
    }
    return super.captureProvider(provider, apiKey: apiKey);
  }
}

class _LockedVault implements VaultService {
  _LockedVault(this._delegate);
  final VaultService _delegate;
  @override
  bool get isEncrypted => _delegate.isEncrypted;
  @override
  bool get isUnlocked => false;
  @override
  Future<void> refreshMarkerFromBackend() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
