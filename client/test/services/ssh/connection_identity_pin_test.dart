import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Pins the connection-identity contract in source: a machine is identified by
/// `(machineId, plan generation)`, never by an address.
void main() {
  const identityFiles = [
    'lib/services/ssh/ssh_client_factory_storage.dart',
    'lib/services/ssh/ssh_client_factory_legacy_storage.dart',
    'lib/services/ssh/ssh_client_factory.dart',
    'lib/services/ssh/worker/ssh_worker_protocol.dart',
    'lib/services/ssh/worker/ssh_profile_worker.dart',
    'lib/services/ssh/worker/ssh_worker_member_core.dart',
    'lib/services/ssh/worker/ssh_worker_forward_core.dart',
    'lib/services/ssh/worker/ssh_worker_storage_client.dart',
    'lib/services/ssh/worker/ssh_worker_member_session.dart',
  ];

  test('no pooled/session identity derives from the address', () {
    for (final path in identityFiles) {
      final source = File(path).readAsStringSync();
      expect(
        source,
        isNot(contains('hostIdentifier')),
        reason:
            '$path must key on (machineId, generation); an address is a dial '
            'attempt, not an identity',
      );
    }
  });

  test('a plan change is retired silently, without tripping the breaker', () {
    final source = File(
      'lib/services/ssh/ssh_client_factory_storage.dart',
    ).readAsStringSync();

    expect(source, contains('void _retireForPlanChange(String profileId)'));
    expect(
      source,
      contains('notifyTransportClose: false'),
      reason:
          'a local re-target must not be reported as a transport close, or the '
          'coordinator turns it into a whole-home outage',
    );
    expect(source, contains('cooldown: false'));
  });

  test('the coordinator ignores a local plan change on the storage plane', () {
    final source = File(
      'lib/services/ssh/ssh_profile_connection_coordinator.dart',
    ).readAsStringSync();

    expect(
      source,
      contains('error.reason == SshTransportCloseReason.profileInvalidated'),
    );
  });

  test('the address-resolving catalogs are gone', () {
    for (final path in [
      'lib/services/ssh/combined_ssh_profile_resolver.dart',
      'lib/repositories/combined_ssh_profile_repository.dart',
      'lib/services/ssh/plane_ssh_profile_resolver.dart',
      'lib/models/ssh_server_profile.dart',
      'lib/repositories/ssh_server_profile_repository.dart',
      'lib/models/remote_target.dart',
    ]) {
      expect(
        File(path).existsSync(),
        isFalse,
        reason: '$path described reachability that now belongs to a connection',
      );
    }
  });

  test('the raw-client connector seam is test-only', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.endsWith('ssh_client_factory.dart')) continue;
      if (entity.readAsStringSync().contains('SshClientConnector')) {
        offenders.add(entity.path);
      }
    }

    expect(
      offenders,
      isEmpty,
      reason: 'only the factory may declare or accept a raw-client dialer',
    );
    expect(
      File('lib/services/ssh/ssh_client_factory.dart').readAsStringSync(),
      contains('test-only'),
      reason: 'the seam must stay documented as test-only',
    );
  });

  test('target ids are decoded in exactly one place', () {
    final offenders = <String>[];
    final prefixes = ["startsWith('ssh:')", "startsWith('wsl:')", "startsWith('termux:')"];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.endsWith('runtime_target_id.dart')) continue;
      // Parses lines printed by the WSL CLI, not target ids.
      if (entity.path.endsWith('host_login_shell_lookup.dart')) continue;
      final source = entity.readAsStringSync();
      if (prefixes.any(source.contains)) offenders.add(entity.path);
    }

    expect(offenders, isEmpty);
  });

  test('the plane catalog carries the address but never a credential', () {
    final source = File(
      'lib/models/connection/catalog_entry.dart',
    ).readAsStringSync();

    // The plane may carry a machine's canonical dial address (host/port/
    // username/authType) so every paired device can reach a home-created
    // machine. It must never carry a secret or a credential pointer — those
    // stay in the vault.
    for (final field in [
      'credentialRef',
      'vaultEntryId',
      'password',
      'privateKey',
    ]) {
      expect(source, isNot(contains(field)));
    }
  });
}
