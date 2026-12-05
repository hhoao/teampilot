import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/vault_entry.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/vault_repository.dart';
import 'package:teampilot/services/connect/paired_relay_tunnel_registry.dart';
import 'package:teampilot/services/connect/phone_relay_tunnel.dart';
import 'package:teampilot/services/vault/encrypted_vault_backend.dart';
import 'package:teampilot/services/vault/keychain_vault_backend.dart';
import 'package:teampilot/services/vault/vault_crypto.dart';
import 'package:teampilot/services/vault/vault_access.dart';
import 'package:teampilot/services/vault/vault_service.dart';

import '../../support/in_memory_filesystem.dart';
import 'embedded_ssh_server_test.dart' show testDevicePem;

class _FakeStore implements SecureKeyValueStore {
  final values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _RecordingTunnel extends PhoneRelayTunnel {
  String? grant;
  String? target;
  String? hostId;
  bool opened = false;

  @override
  bool get isClosed => !opened;

  @override
  InternetAddress get address => InternetAddress.loopbackIPv4;

  @override
  int get port => 1234;

  @override
  Future<void> open({
    required Uri relayUrl,
    required String hostId,
    required String channel,
    String? deviceId,
    String? inviteToken,
    String? relayGrant,
    String? target,
  }) async {
    opened = true;
    grant = relayGrant;
    this.target = target;
    this.hostId = hostId;
  }

  @override
  Future<void> close() async {
    opened = false;
  }
}

VaultService _newVault() => VaultService(
  keychainBackend: KeychainVaultBackend(_FakeStore()),
  encryptedBackend: EncryptedVaultBackend(
    repository: VaultRepository(
      rootDir: '/root/vault',
      fs: InMemoryFilesystem(pathContext: p.Context(style: p.Style.posix)),
    ),
    crypto: const VaultCrypto(memoryKiB: 256, iterations: 1, parallelism: 1),
  ),
);

const _pairedProfile = SshProfile(
  id: 'p1',
  name: 'Paired',
  host: '127.0.0.1',
  username: 'u',
  pairedDesktopId: 'desktop-1',
  relayUrl: 'ws://127.0.0.1:9999/relay',
  vaultEntryId: 'v1',
);

const _legacyProfile = SshProfile(
  id: 'p2',
  name: 'Legacy',
  host: '127.0.0.1',
  username: 'u',
);

void main() {
  test('reads the relay grant from the linked vault entry first', () async {
    final vault = _newVault();
    await vault.initialize();
    await vault.upsert(
      const VaultEntry(
        id: 'v1',
        type: VaultEntryType.sshPassword,
        title: 'Paired',
        fields: {'relayGrant': 'vault-grant'},
      ),
    );
    final credentials = InMemorySshCredentialStore();
    await credentials.saveRelayGrant('p1', 'legacy-grant');
    final registry = PairedRelayTunnelRegistry(
      credentialStore: credentials,
      vault: VaultAccess(vault),
    );

    expect(await registry.relayGrantFor(_pairedProfile), 'vault-grant');
    expect(await registry.relayGrantFor(_legacyProfile), isNull);
  });

  test('falls back to the keychain grant when the vault is locked', () async {
    final vault = _newVault();
    await vault.initialize();
    await vault.enableEncryptedBackend('passphrase');
    vault.lock();
    final credentials = InMemorySshCredentialStore();
    await credentials.saveRelayGrant('p1', 'keychain-grant');
    final registry = PairedRelayTunnelRegistry(
      credentialStore: credentials,
      vault: VaultAccess(vault),
    );

    expect(await registry.relayGrantFor(_pairedProfile), 'keychain-grant');
  });

  test('falls back to the keychain grant when the entry has none', () async {
    final vault = _newVault();
    await vault.initialize();
    await vault.upsert(
      const VaultEntry(
        id: 'v1',
        type: VaultEntryType.sshPassword,
        title: 'Paired',
        fields: {'host': '127.0.0.1', 'username': 'u'},
      ),
    );
    final credentials = InMemorySshCredentialStore();
    await credentials.saveRelayGrant('p1', 'keychain-grant');
    final registry = PairedRelayTunnelRegistry(
      credentialStore: credentials,
      vault: VaultAccess(vault),
    );

    expect(await registry.relayGrantFor(_pairedProfile), 'keychain-grant');
  });

  test('uses the keychain grant when no vault is configured', () async {
    final credentials = InMemorySshCredentialStore();
    await credentials.saveRelayGrant('p1', 'keychain-grant');
    final registry = PairedRelayTunnelRegistry(credentialStore: credentials);

    expect(await registry.relayGrantFor(_pairedProfile), 'keychain-grant');
  });

  test('ensureSshTunnel dials with the vault grant', () async {
    final vault = _newVault();
    await vault.initialize();
    await vault.upsert(
      const VaultEntry(
        id: 'v1',
        type: VaultEntryType.sshPassword,
        title: 'Paired',
        fields: {'relayGrant': 'vault-grant'},
      ),
    );
    final credentials = InMemorySshCredentialStore();
    await credentials.saveDevicePrivateKey(testDevicePem);
    await credentials.saveRelayGrant('p1', 'keychain-grant');
    final tunnel = _RecordingTunnel();
    final registry = PairedRelayTunnelRegistry(
      credentialStore: credentials,
      vault: VaultAccess(vault),
      tunnelFactory: () => tunnel,
    );

    final target = await registry.ensureSshTunnel(_pairedProfile);

    expect(tunnel.opened, isTrue);
    expect(tunnel.grant, 'vault-grant');
    expect(target.port, 1234);
  });

  test('ensureSshTunnel dials with the keychain grant when locked', () async {
    final vault = _newVault();
    await vault.initialize();
    await vault.enableEncryptedBackend('passphrase');
    vault.lock();
    final credentials = InMemorySshCredentialStore();
    await credentials.saveDevicePrivateKey(testDevicePem);
    await credentials.saveRelayGrant('p1', 'keychain-grant');
    final tunnel = _RecordingTunnel();
    final registry = PairedRelayTunnelRegistry(
      credentialStore: credentials,
      vault: VaultAccess(vault),
      tunnelFactory: () => tunnel,
    );

    await registry.ensureSshTunnel(_pairedProfile);

    expect(tunnel.grant, 'keychain-grant');
  });

  test('ensureHomeRoutedTunnel dials the workload address via the home pairing',
      () async {
    final credentials = InMemorySshCredentialStore();
    await credentials.saveDevicePrivateKey(testDevicePem);
    await credentials.saveRelayGrant('home-1', 'home-grant');
    final tunnel = _RecordingTunnel();
    final registry = PairedRelayTunnelRegistry(
      credentialStore: credentials,
      tunnelFactory: () => tunnel,
    );
    const home = SshProfile(
      id: 'home-1',
      name: 'home',
      host: '10.0.0.1',
      username: 'u',
      pairedDesktopId: 'desktop-1',
      relayUrl: 'ws://127.0.0.1:9999/relay',
    );
    const workload = SshProfile(
      id: 'w1',
      name: 'work',
      host: '192.168.1.50',
      port: 2222,
      username: 'u',
    );

    final target = await registry.ensureHomeRoutedTunnel(
      workload: workload,
      home: home,
    );

    expect(tunnel.opened, isTrue);
    // Runs over the home pairing, but dials the workload host's address.
    expect(tunnel.hostId, 'desktop-1');
    expect(tunnel.grant, 'home-grant');
    expect(tunnel.target, '192.168.1.50:2222');
    expect(target.port, 1234);

    // Cached under the workload id so the existing resolver routes it there,
    // never under the home id.
    expect((await registry.targetFor('w1'))?.port, 1234);
    expect(await registry.targetFor('home-1'), isNull);

    // A second call reuses the open tunnel instead of re-opening.
    await registry.ensureHomeRoutedTunnel(workload: workload, home: home);
    expect(tunnel.opened, isTrue);
  });

  group('resolveWorkloadDialTarget', () {
    const home = SshProfile(
      id: 'home-1',
      name: 'home',
      host: '10.0.0.1',
      username: 'u',
      pairedDesktopId: 'desktop-1',
      relayUrl: 'ws://127.0.0.1:9999/relay',
    );
    const workload = SshProfile(
      id: 'w1',
      name: 'work',
      host: '192.168.1.50',
      port: 2222,
      username: 'u',
    );

    Future<PairedRelayTunnelRegistry> registryWithGrant(
      _RecordingTunnel tunnel,
    ) async {
      final credentials = InMemorySshCredentialStore();
      await credentials.saveDevicePrivateKey(testDevicePem);
      await credentials.saveRelayGrant('home-1', 'home-grant');
      return PairedRelayTunnelRegistry(
        credentialStore: credentials,
        tunnelFactory: () => tunnel,
      );
    }

    test('dials directly when the workload host is reachable', () async {
      final tunnel = _RecordingTunnel();
      final registry = await registryWithGrant(tunnel);
      final target = await resolveWorkloadDialTarget(
        profile: workload,
        tunnels: registry,
        home: home,
        reachable: (host, port) async => true,
      );
      expect(target, isNull);
      expect(tunnel.opened, isFalse);
    });

    test('routes through home when the workload host is unreachable', () async {
      final tunnel = _RecordingTunnel();
      final registry = await registryWithGrant(tunnel);
      final target = await resolveWorkloadDialTarget(
        profile: workload,
        tunnels: registry,
        home: home,
        reachable: (host, port) async => false,
      );
      expect(target?.port, 1234);
      expect(tunnel.target, '192.168.1.50:2222');
    });

    test('leaves a paired profile, the home, and a missing home alone',
        () async {
      final tunnel = _RecordingTunnel();
      final registry = await registryWithGrant(tunnel);
      const paired = SshProfile(
        id: 'p1',
        name: 'paired',
        host: '1.1.1.1',
        username: 'u',
        pairedDesktopId: 'desktop-1',
        relayUrl: 'ws://127.0.0.1:9999/relay',
      );
      Future<bool> unreachable(String host, int port) async => false;

      expect(
        await resolveWorkloadDialTarget(
          profile: paired,
          tunnels: registry,
          home: home,
          reachable: unreachable,
        ),
        isNull,
      );
      expect(
        await resolveWorkloadDialTarget(
          profile: home,
          tunnels: registry,
          home: home,
          reachable: unreachable,
        ),
        isNull,
      );
      expect(
        await resolveWorkloadDialTarget(
          profile: workload,
          tunnels: registry,
          home: null,
          reachable: unreachable,
        ),
        isNull,
      );
      expect(tunnel.opened, isFalse);
    });

    test('falls back to the SSH jump for a direct-SSH (non-relay) home',
        () async {
      final tunnel = _RecordingTunnel();
      final registry = await registryWithGrant(tunnel);
      // A direct-SSH home: paired, but no relay URL, so no relay tunnel.
      const directHome = SshProfile(
        id: 'home-2',
        name: 'direct',
        host: '115.159.107.142',
        username: 'u',
        pairedDesktopId: 'desktop-1',
      );
      var jumpedFor = '';
      final target = await resolveWorkloadDialTarget(
        profile: workload,
        tunnels: registry,
        home: directHome,
        reachable: (host, port) async => false,
        viaHomeJump: (w) async {
          jumpedFor = w.id;
          return (address: InternetAddress.loopbackIPv4, port: 9999);
        },
      );
      expect(jumpedFor, 'w1');
      expect(target?.port, 9999);
    });

    test('a directly reachable relay-paired home prefers the jump', () async {
      final tunnel = _RecordingTunnel();
      final registry = await registryWithGrant(tunnel);
      var jumpedFor = '';
      // The workload is unreachable, but the home itself is reachable: the
      // two-hop jump beats device -> relay -> home.
      final target = await resolveWorkloadDialTarget(
        profile: workload,
        tunnels: registry,
        home: home,
        reachable: (host, port) async => host == '10.0.0.1',
        viaHomeJump: (w) async {
          jumpedFor = w.id;
          return (address: InternetAddress.loopbackIPv4, port: 7777);
        },
      );
      expect(jumpedFor, 'w1');
      expect(target?.port, 7777);
      expect(
        tunnel.opened,
        isFalse,
        reason: 'the relay hop must be skipped when the home is reachable',
      );
    });

    test('an open tunnel is bypassed when the target is reachable', () async {
      final tunnel = _RecordingTunnel();
      final registry = await registryWithGrant(tunnel);
      await registry.ensureHomeRoutedTunnel(workload: workload, home: home);
      expect(tunnel.opened, isTrue);

      final target = await resolveWorkloadDialTarget(
        profile: workload,
        tunnels: registry,
        home: home,
        reachable: (host, port) async => true,
      );
      expect(target, isNull, reason: 'reachable targets dial directly');
    });
  });
}
