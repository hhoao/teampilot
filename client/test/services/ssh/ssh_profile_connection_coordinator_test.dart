import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/services/remote/remote_connection_monitor.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import '../../support/direct_ssh_client_factory.dart';
import 'package:teampilot/services/ssh/ssh_connection_events.dart';
import 'package:teampilot/services/ssh/ssh_connection_gate.dart';
import 'package:teampilot/services/ssh/ssh_profile_connection_coordinator.dart';
import 'package:teampilot/services/ssh/ssh_profile_reconnect_policy.dart';
import 'package:teampilot/services/ssh/ssh_transport_close.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_storage_types.dart';

import '../../support/post_frame_test_harness.dart';

void main() {
  test(
    'transport close coalesces and notifies coordinator once per wave',
    () async {
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      final notifications = <String>[];
      final events = SshConnectionEvents();
      final factory = DirectSshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        events: events,
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _ClosableClient();
        },
      );
      final coordinator = SshProfileConnectionCoordinator(
        factory: factory,
        events: events,
        profileResolver: (_) => profile,
        policy: const SshProfileReconnectPolicy(
          disconnectCoalesce: Duration(milliseconds: 50),
          maxAttempts: 0,
        ),
        onDisconnect: (profileId, error, _) => notifications.add(profileId),
      );

      final first = await factory.clientForStorage(profile);
      final second = await factory.createMemberClient(profile);
      first.close();
      second.close();

      await waitUntil(() => notifications.isNotEmpty);
      expect(notifications, ['p1']);
      expect(
        coordinator.monitorFor('p1').state.status,
        RemoteConnectionStatus.down,
      );

      await factory.clientForStorage(profile);
      expect(notifications.length, 1);
      await coordinator.dispose();
    },
  );

  test(
    'a transient storage-plane retirement does not take the home down',
    () async {
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );
      final notifications = <String>[];
      final events = SshConnectionEvents();
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        events: events,
      );
      final coordinator = SshProfileConnectionCoordinator(
        factory: factory,
        events: events,
        profileResolver: (_) => profile,
        policy: const SshProfileReconnectPolicy(
          disconnectCoalesce: Duration(milliseconds: 20),
          maxAttempts: 0,
        ),
        onDisconnect: (profileId, error, _) => notifications.add(profileId),
      );

      events.onTransportClosed?.call(
        profile.id,
        const SshTransportClosed(
          reason: SshTransportCloseReason.transportError,
          plane: SshTransportPlane.storage,
        ),
        StackTrace.empty,
      );

      await Future<void>.delayed(const Duration(milliseconds: 50));
      // Plane-scoped: no home disconnect notification / no plane teardown.
      expect(notifications, isEmpty);
      // But the I/O breaker MUST trip so consumers fail fast instead of all
      // reopening the dead storage plane at once (the retire/reopen storm).
      expect(coordinator.gate.isDown(profile.id), isTrue);
      await coordinator.dispose();
    },
  );

  test(
    'intentional memberSessionClosed does not mark durable home down',
    () async {
      var createCount = 0;
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      final notifications = <String>[];
      final events = SshConnectionEvents();
      final factory = DirectSshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        events: events,
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          createCount += 1;
          return _ClosableClient();
        },
      );
      final coordinator = SshProfileConnectionCoordinator(
        factory: factory,
        events: events,
        profileResolver: (_) => profile,
        policy: const SshProfileReconnectPolicy(
          disconnectCoalesce: Duration(milliseconds: 50),
          initialDelay: Duration(milliseconds: 20),
          maxAttempts: 3,
        ),
        onDisconnect: (profileId, error, _) => notifications.add(profileId),
      );

      await coordinator.userConnect(profile);
      expect(createCount, 1);
      expect(factory.hasLiveStorageClient(profile.id), isTrue);

      final member = await factory.createMemberClient(profile);
      expect(createCount, 2);
      factory.prepareClientClose(
        member,
        reason: SshTransportCloseReason.memberSessionClosed,
      );
      member.close();

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(notifications, isEmpty);
      expect(factory.hasLiveStorageClient(profile.id), isTrue);
      expect(
        coordinator.monitorFor(profile.id).state.status,
        isNot(RemoteConnectionStatus.down),
      );
      expect(
        coordinator.monitorFor(profile.id).state.status,
        isNot(RemoteConnectionStatus.reconnecting),
      );
      expect(createCount, 2);
      await coordinator.dispose();
    },
  );

  test('unexpected member close still downs durable home', () async {
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final notifications = <String>[];
    final events = SshConnectionEvents();
    final factory = DirectSshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      events: events,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _ClosableClient();
      },
    );
    final coordinator = SshProfileConnectionCoordinator(
      factory: factory,
      events: events,
      profileResolver: (_) => profile,
      policy: const SshProfileReconnectPolicy(
        disconnectCoalesce: Duration(milliseconds: 50),
        maxAttempts: 0,
      ),
      onDisconnect: (profileId, error, _) => notifications.add(profileId),
    );

    await coordinator.userConnect(profile);
    final member = await factory.createMemberClient(profile);
    member.close(); // no prepareClientClose → remotePeerClosed

    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(notifications, ['p1']);
    expect(
      coordinator.monitorFor(profile.id).state.status,
      RemoteConnectionStatus.down,
    );
    await coordinator.dispose();
  });

  test('reconnectStorage serializes concurrent attempts', () async {
    var createCount = 0;
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final events = SshConnectionEvents();
    final factory = DirectSshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      events: events,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        createCount += 1;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return _InstantAuthClient();
      },
    );
    final coordinator = SshProfileConnectionCoordinator(
      factory: factory,
      events: events,
      profileResolver: (_) => profile,
    );

    final attempts = await Future.wait([
      coordinator.reconnectStorage(profile),
      coordinator.reconnectStorage(profile),
    ]);

    expect(attempts.length, 2);
    expect(createCount, 1);
    expect(
      coordinator.monitorFor('p1').state.status,
      RemoteConnectionStatus.connected,
    );
    await coordinator.dispose();
  });

  test('hostkey verification failures do not schedule reconnect', () async {
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    var createCount = 0;
    final events = SshConnectionEvents();
    final factory = DirectSshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      events: events,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        createCount += 1;
        return _ClosableClient();
      },
    );
    final coordinator = SshProfileConnectionCoordinator(
      factory: factory,
      events: events,
      profileResolver: (_) => profile,
      policy: const SshProfileReconnectPolicy(
        disconnectCoalesce: Duration(milliseconds: 20),
        maxAttempts: 3,
      ),
    );

    final client = await factory.clientForStorage(profile);
    events.onTransportClosed?.call(
      profile.id,
      SSHHostkeyError('Hostkey verification failed'),
      StackTrace.current,
    );
    client.close();

    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(createCount, 1);
    expect(coordinator.gate.isSuspended(profile.id), isTrue);
    await coordinator.dispose();
  });

  test('userDisconnect suspends the gate and userConnect resumes it', () async {
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );
    final events = SshConnectionEvents();
    final factory = DirectSshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      events: events,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _InstantAuthClient();
      },
    );
    final coordinator = SshProfileConnectionCoordinator(
      factory: factory,
      events: events,
      profileResolver: (_) => profile,
    );

    await coordinator.userConnect(profile);
    expect(coordinator.gate.isSuspended(profile.id), isFalse);

    await coordinator.userDisconnect(profile.id);
    expect(coordinator.gate.isSuspended(profile.id), isTrue);

    await coordinator.userConnect(profile);
    expect(coordinator.gate.isSuspended(profile.id), isFalse);
    await coordinator.dispose();
  });

  test(
    'userDisconnect sets latch and skips auto-reconnect after transport close',
    () async {
      var createCount = 0;
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      final events = SshConnectionEvents();
      final factory = DirectSshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        events: events,
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          createCount += 1;
          return _ClosableClient();
        },
      );
      final coordinator = SshProfileConnectionCoordinator(
        factory: factory,
        events: events,
        profileResolver: (_) => profile,
        policy: const SshProfileReconnectPolicy(
          disconnectCoalesce: Duration(milliseconds: 20),
          initialDelay: Duration(milliseconds: 30),
          maxAttempts: 3,
        ),
      );

      await coordinator.userConnect(profile);
      expect(createCount, 1);

      await coordinator.userDisconnect(profile.id);
      expect(coordinator.isUserDisconnectLatched(profile.id), isTrue);

      events.onTransportClosed?.call(
        profile.id,
        const SshTransportClosed(
          reason: SshTransportCloseReason.remotePeerClosed,
          plane: SshTransportPlane.storage,
        ),
        StackTrace.empty,
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(createCount, 1);
      expect(coordinator.isUserDisconnectLatched(profile.id), isTrue);
      expect(
        coordinator.monitorFor('p1').state.status,
        RemoteConnectionStatus.down,
      );
      await coordinator.dispose();
    },
  );

  test('sshd penalty refusals reset attempts and keep retrying', () async {
    var createCount = 0;
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final events = SshConnectionEvents();
    final factory = DirectSshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      events: events,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        createCount += 1;
        if (createCount == 1) {
          return _InstantAuthClient();
        }
        throw SSHHandshakeError('Invalid version: Not allowed at this time');
      },
    );
    final coordinator = SshProfileConnectionCoordinator(
      factory: factory,
      events: events,
      profileResolver: (_) => profile,
      // maxAttempts 1: a normal failure would stop after the first retry, so
      // reaching a third create proves penalty refusals reset the count.
      policy: const SshProfileReconnectPolicy(
        disconnectCoalesce: Duration(milliseconds: 10),
        initialDelay: Duration(milliseconds: 5),
        penaltyBackoff: Duration(milliseconds: 40),
        maxAttempts: 1,
      ),
    );

    final client = await factory.createMemberClient(profile);
    client.close();

    await waitUntil(
      () => createCount >= 3,
      timeout: const Duration(seconds: 5),
    );
    expect(createCount, greaterThanOrEqualTo(3));
    await coordinator.dispose();
  });

  test('userConnect clears latch and opens storage pool', () async {
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final events = SshConnectionEvents();
    final factory = DirectSshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      events: events,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _InstantAuthClient();
      },
    );
    final coordinator = SshProfileConnectionCoordinator(
      factory: factory,
      events: events,
      profileResolver: (_) => profile,
    );

    await coordinator.userConnect(profile);
    expect(factory.hasLiveStorageClient(profile.id), isTrue);
    expect(coordinator.isUserDisconnectLatched(profile.id), isFalse);
    await coordinator.dispose();
  });

  test(
    'external clientForStorage after userDisconnect clears latch via pool observation',
    () async {
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      final events = SshConnectionEvents();
      final factory = DirectSshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        events: events,
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _InstantAuthClient();
        },
      );
      final coordinator = SshProfileConnectionCoordinator(
        factory: factory,
        events: events,
        profileResolver: (_) => profile,
      );

      await coordinator.userConnect(profile);
      await coordinator.userDisconnect(profile.id);
      expect(coordinator.isUserDisconnectLatched(profile.id), isTrue);

      await factory.clientForStorage(profile);
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.isUserDisconnectLatched(profile.id), isFalse);
      await coordinator.dispose();
    },
  );

  test(
    'userDisconnect aborts in-flight reconnect without leaving pool open',
    () async {
      var createCount = 0;
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      final sessionSignals = <String>[];
      final events = SshConnectionEvents();
      final factory = DirectSshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        events: events,
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          createCount += 1;
          if (createCount > 1) {
            await Future<void>.delayed(const Duration(milliseconds: 150));
          }
          return _InstantAuthClient();
        },
      );
      final coordinator = SshProfileConnectionCoordinator(
        factory: factory,
        events: events,
        profileResolver: (_) => profile,
        policy: const SshProfileReconnectPolicy(
          disconnectCoalesce: Duration(milliseconds: 10),
          initialDelay: Duration.zero,
          maxAttempts: 3,
        ),
      );
      coordinator.sessionReconnectSignals.listen(sessionSignals.add);

      await coordinator.userConnect(profile);
      final storage = await factory.clientForStorage(profile);
      storage.close();
      final member = await factory.createMemberClient(profile);
      member.close();

      await waitUntil(
        () =>
            coordinator.monitorFor('p1').state.status ==
            RemoteConnectionStatus.reconnecting,
        timeout: const Duration(seconds: 10),
      );

      await coordinator.userDisconnect(profile.id);

      await waitUntil(
        () =>
            coordinator.isUserDisconnectLatched(profile.id) &&
            !factory.hasLiveStorageClient(profile.id) &&
            sessionSignals.isEmpty &&
            coordinator.monitorFor('p1').state.status ==
                RemoteConnectionStatus.down,
        timeout: const Duration(seconds: 10),
      );
      await coordinator.dispose();
    },
  );

  test('a failed lazy dial starts the coordinator retry loop', () async {
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );
    var attempts = 0;
    final events = SshConnectionEvents();
    final factory = DirectSshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      events: events,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        throw const SshWorkerTransportException(
          'refused',
          code: 'socket_error',
        );
      },
    );
    final coordinator = SshProfileConnectionCoordinator(
      factory: factory,
      events: events,
      profileResolver: (_) => profile,
      policy: const SshProfileReconnectPolicy(
        maxAttempts: 1,
        initialDelay: Duration(milliseconds: 10),
        maxDelay: Duration(milliseconds: 20),
        disconnectCoalesce: Duration.zero,
      ),
      onReconnectAttempt: (_, _) => attempts++,
    );

    // The pure pool no longer writes dial state: a lazy dial must go through
    // the gate owner so its failure trips `onDown` and starts the retry loop.
    await expectLater(
      coordinator.reconnectStorage(profile),
      throwsA(isA<SshWorkerTransportException>()),
    );
    await waitUntil(() => attempts >= 1, timeout: const Duration(seconds: 2));

    await coordinator.dispose();
  });

  test(
    'a waiting consumer keeps the retry loop alive past maxAttempts',
    () async {
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );
      var attempts = 0;
      final events = SshConnectionEvents();
      final factory = DirectSshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        events: events,
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          throw const SshWorkerTransportException(
            'refused',
            code: 'socket_error',
          );
        },
      );
      final coordinator = SshProfileConnectionCoordinator(
        factory: factory,
        events: events,
        profileResolver: (_) => profile,
        policy: const SshProfileReconnectPolicy(
          maxAttempts: 1,
          initialDelay: Duration(milliseconds: 10),
          maxDelay: Duration(milliseconds: 20),
          disconnectCoalesce: Duration.zero,
        ),
        onReconnectAttempt: (_, _) => attempts++,
      );

      await expectLater(
        coordinator.reconnectStorage(profile),
        throwsA(isA<SshWorkerTransportException>()),
      );
      expect(coordinator.gate.isDown(profile.id), isTrue);

      final waiter = expectLater(
        coordinator.gate.waitUntilUp(profile.id),
        throwsA(isA<SshProfileDownException>()),
      );
      await waitUntil(() => attempts >= 2, timeout: const Duration(seconds: 2));

      await coordinator.userDisconnect(profile.id);
      await waiter;
      await coordinator.dispose();
    },
  );
  test(
    'a last-good endpoint switch reuses the lease and never trips the gate',
    () async {
      const lan = SshReachabilityEndpoint(
        kind: SshEndpointKind.lan,
        host: '10.0.0.5',
        port: 22,
      );
      const extra = SshReachabilityEndpoint(
        kind: SshEndpointKind.extra,
        host: '203.0.113.9',
        port: 22,
      );
      const lanWin = SshProfile(
        id: 'p1',
        name: 'dev',
        host: '10.0.0.5',
        username: 'alice',
        endpoints: [lan, extra],
        lastGoodKind: SshEndpointKind.lan,
      );
      const extraWin = SshProfile(
        id: 'p1',
        name: 'dev',
        host: '203.0.113.9',
        username: 'alice',
        endpoints: [lan, extra],
        lastGoodKind: SshEndpointKind.extra,
      );
      var dials = 0;
      var current = lanWin;
      final events = SshConnectionEvents();
      final gate = SshConnectionGate();
      final factory = DirectSshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        events: events,
        ioGuard: gate.beforeIo,
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          dials++;
          return _ClosableClient();
        },
      );
      final coordinator = SshProfileConnectionCoordinator(
        factory: factory,
        events: events,
        profileResolver: (_) => current,
        gate: gate,
      );

      await coordinator.userConnect(lanWin);

      // The address set is unchanged, so the plan generation is too: the pool
      // must keep the live lease instead of retiring and re-dialing.
      current = extraWin;
      await coordinator.userConnect(extraWin);

      expect(dials, 1, reason: 'same plan must not re-dial');
      expect(gate.isDown('p1'), isFalse);
      expect(() => gate.beforeIo('p1'), returnsNormally);

      await coordinator.dispose();
      await factory.close();
    },
  );

  test('a plan change re-dials without tripping the gate', () async {
    const original = SshProfile(
      id: 'p1',
      name: 'dev',
      host: '10.0.0.5',
      username: 'alice',
    );
    const moved = SshProfile(
      id: 'p1',
      name: 'dev',
      host: '10.0.0.9',
      username: 'alice',
    );
    var dials = 0;
    var current = original;
    final notifications = <String>[];
    final events = SshConnectionEvents();
    final gate = SshConnectionGate();
    final factory = DirectSshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      events: events,
      ioGuard: gate.beforeIo,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        dials++;
        return _ClosableClient();
      },
    );
    final coordinator = SshProfileConnectionCoordinator(
      factory: factory,
      events: events,
      profileResolver: (_) => current,
      gate: gate,
      onDisconnect: (profileId, error, _) => notifications.add(profileId),
    );

    await coordinator.userConnect(original);
    current = moved;
    await coordinator.userConnect(moved);

    // A local re-target is not a connection failure: it re-dials under the new
    // plan and must never turn into a down gate or a disconnect wave.
    expect(dials, 2);
    expect(gate.isDown('p1'), isFalse);
    expect(() => gate.beforeIo('p1'), returnsNormally);
    expect(notifications, isEmpty);

    await coordinator.dispose();
    await factory.close();
  });
}

class _InstantAuthClient extends SSHClient {
  _InstantAuthClient() : super(_FakeSSHSocket(), username: 'test');

  @override
  Future<void> get authenticated => Future.value();

  @override
  Future<void> ping() async {}
}

class _ClosableClient extends SSHClient {
  _ClosableClient() : super(_FakeSSHSocket(), username: 'test');

  @override
  Future<void> get authenticated => Future.value();

  @override
  Future<void> ping() async {}
}

class _FakeSSHSocket implements SSHSocket {
  final _inputController = StreamController<Uint8List>();
  final _doneCompleter = Completer<void>();

  @override
  Stream<Uint8List> get stream => _inputController.stream;

  @override
  StreamSink<List<int>> get sink => _NoopSink();

  @override
  Future<void> get done => _doneCompleter.future;

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
    await _inputController.close();
  }

  @override
  void destroy() {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
    unawaited(_inputController.close());
  }
}

class _NoopSink implements StreamSink<List<int>> {
  @override
  void add(List<int> data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final _ in stream) {}
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> get done async {}
}
