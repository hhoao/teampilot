import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_protocol.dart';

void main() {
  test(
    'factory auth bridge resolves owner vault entry for plane rows',
    () async {
      final requested = <String>[];
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        vaultCredentials: (entryId, field) async {
          requested.add('$entryId/$field');
          return 'vault-secret';
        },
        vaultEntryIdFor: (profileId) async => 'owner-entry-1',
      );
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      final reply = await factory.workerAuthHandlerFor(profile)(
        SshWorkerAuthChallenge.password(
          requestId: 'password-owner',
          profileId: profile.id,
        ),
      );

      expect(reply.secretValue, 'vault-secret');
      expect(requested, ['owner-entry-1/password']);
    },
  );

  test('clientForStorage rebuilds when keepalive probe fails', () async {
    var createCount = 0;
    var pingCount = 0;
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        createCount += 1;
        return _ProbeFailClient(() {
          pingCount += 1;
          return pingCount > 1;
        });
      },
    );

    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final first = await factory.clientForStorage(profile);
    final second = await factory.clientForStorage(profile);

    expect(createCount, 2);
    expect(identical(first, second), isFalse);
    expect(first.isClosed, isTrue);
    expect(factory.hasLiveStorageClient(profile.id), isTrue);
  });

  test(
    'clientForStorage skips probe while another storage op is in flight',
    () async {
      var pingCount = 0;
      var createCount = 0;
      final gate = Completer<void>();
      late final _BlockingRunClient client;
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          createCount += 1;
          return client;
        },
      );
      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );
      client = _BlockingRunClient(gate.future, [])
        ..onPing = () {
          pingCount += 1;
          throw StateError('probe should not run');
        };

      await factory.clientForStorage(profile);
      pingCount = 0;
      final op = factory.runOnStorageWithStdin(
        profile,
        'bash -s',
        stdin: utf8.encode('sleep'),
      );
      await Future<void>.delayed(Duration.zero);

      final second = await factory.clientForStorage(profile);
      expect(identical(second, client), isTrue);
      expect(createCount, 1);
      expect(pingCount, 0);

      gate.complete();
      await op;
    },
  );

  test('runOnStorageWithStdin rejects exec commands over 1024 bytes', () async {
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _InstantAuthClient();
      },
    );
    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );
    final command = 'echo ${'x' * 1024}';
    expect(utf8.encode(command).length, greaterThan(1024));
    expect(
      () => factory.runOnStorageWithStdin(
        profile,
        command,
        stdin: utf8.encode('ignored'),
      ),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('1024')),
      ),
    );
  });

  test(
    'clientForStorage reuses the same pooled client for one profile',
    () async {
      var createCount = 0;
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          createCount += 1;
          return _InstantAuthClient();
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      final first = await factory.clientForStorage(profile);
      final second = await factory.clientForStorage(profile);

      expect(identical(first, second), isTrue);
      expect(createCount, 1);
      expect(first.isClosed, isFalse);
    },
  );

  test('disconnectProfile closes and drops pooled client', () async {
    var createCount = 0;
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        createCount += 1;
        return _InstantAuthClient();
      },
    );

    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final client = await factory.clientForStorage(profile);
    factory.disconnectProfile('p1');

    // Graceful disconnect is asynchronous (SSH_MSG_DISCONNECT then close).
    await client.done;
    expect(client.isClosed, isTrue);

    await factory.clientForStorage(profile);
    expect(createCount, 2);
  });

  test(
    'disconnectProfile drains tracked storage operations before closing',
    () async {
      final disconnected = <String>[];
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        drainGracePeriod: const Duration(seconds: 1),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _RecordingDisconnectClient(disconnected, profile.id);
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );
      final client = await factory.clientForStorage(profile);
      final operation = Completer<void>();
      final tracked = factory.runTracked(profile.id, () => operation.future);

      factory.disconnectProfile(profile.id);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(client.isClosed, isFalse);
      expect(disconnected, isEmpty);

      operation.complete();
      await tracked;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(disconnected, [profile.id]);
    },
  );

  test('clientForStorage reconnects when host identity changes', () async {
    var createCount = 0;
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        createCount += 1;
        return _InstantAuthClient();
      },
    );

    const profileV1 = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'one.example.com',
      username: 'alice',
    );
    const profileV2 = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'two.example.com',
      username: 'alice',
    );

    final first = await factory.clientForStorage(profileV1);
    final second = await factory.clientForStorage(profileV2);

    expect(identical(first, second), isFalse);
    expect(first.isClosed, isTrue);
    expect(second.isClosed, isFalse);
    expect(createCount, 2);
  });

  test(
    'hasLiveStorageClient is false until clientForStorage succeeds',
    () async {
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _InstantAuthClient();
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      expect(factory.hasLiveStorageClient(profile.id), isFalse);
      await factory.clientForStorage(profile);
      expect(factory.hasLiveStorageClient(profile.id), isTrue);
    },
  );

  test(
    'hasLiveStorageClient stays false while authentication is pending',
    () async {
      final authGate = Completer<void>();
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _DelayedAuthClient(authGate.future);
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      expect(factory.hasLiveStorageClient(profile.id), isFalse);
      final pending = factory.clientForStorage(profile);
      expect(factory.hasLiveStorageClient(profile.id), isFalse);
      authGate.complete();
      await pending;
      expect(factory.hasLiveStorageClient(profile.id), isTrue);
    },
  );

  test('storagePoolChanges emits on open and disconnectProfile', () async {
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return _InstantAuthClient();
      },
    );

    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final events = <String>[];
    final sub = factory.storagePoolChanges.listen(events.add);
    await factory.clientForStorage(profile);
    factory.disconnectProfile(profile.id);
    await Future<void>.delayed(Duration.zero);
    expect(events, [profile.id, profile.id]);
    await sub.cancel();
  });

  test(
    'auth failure leaves hasLiveStorageClient false and emits no open',
    () async {
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _FailAuthClient();
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      final events = <String>[];
      final sub = factory.storagePoolChanges.listen(events.add);
      await expectLater(
        factory.clientForStorage(profile),
        throwsA(isA<StateError>()),
      );
      expect(factory.hasLiveStorageClient(profile.id), isFalse);
      expect(events, isEmpty);
      await sub.cancel();
    },
  );

  test(
    'storagePoolChanges emits when transport closes pooled client',
    () async {
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _InstantAuthClient();
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      final client = await factory.clientForStorage(profile);
      expect(factory.hasLiveStorageClient(profile.id), isTrue);

      final events = <String>[];
      final sub = factory.storagePoolChanges.listen(events.add);
      client.close();
      await client.done;
      await Future<void>.delayed(Duration.zero);

      expect(events, [profile.id]);
      expect(factory.hasLiveStorageClient(profile.id), isFalse);
      await sub.cancel();
    },
  );

  test('handshake gate bounds concurrent connects per profile', () async {
    var inFlight = 0;
    var maxInFlight = 0;
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      maxConcurrentHandshakes: 2,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        inFlight += 1;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        inFlight -= 1;
        return _InstantAuthClient();
      },
    );

    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    final clients = await Future.wait([
      for (var i = 0; i < 6; i++) factory.createMemberClient(profile),
    ]);
    expect(clients.length, 6);
    expect(maxInFlight, 2);
  });

  test('handshake gate slots are per profile host', () async {
    var inFlight = 0;
    var maxInFlight = 0;
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      maxConcurrentHandshakes: 1,
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        inFlight += 1;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        inFlight -= 1;
        return _InstantAuthClient();
      },
    );

    const first = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'one.example.com',
      username: 'alice',
    );
    const second = SshProfile(
      id: 'p2',
      name: 'prod',
      host: 'two.example.com',
      username: 'alice',
    );

    await Future.wait([
      factory.createMemberClient(first),
      factory.createMemberClient(second),
    ]);
    expect(maxInFlight, 2);
  });

  test(
    'disconnectProfile tears down with a protocol-level disconnect',
    () async {
      final disconnected = <String>[];
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return _RecordingDisconnectClient(disconnected, profile.id);
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      await factory.clientForStorage(profile);
      expect(factory.hasLiveStorageClient(profile.id), isTrue);

      factory.disconnectProfile(profile.id);
      await Future<void>.delayed(Duration.zero);
      expect(disconnected, [profile.id]);
      expect(factory.hasLiveStorageClient(profile.id), isFalse);
    },
  );

  test(
    'disconnectProfile waits for in-flight storage op before closing',
    () async {
      final gate = Completer<void>();
      final disconnectCalls = <int>[];
      late final _BlockingRunClient client;
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return client;
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      client = _BlockingRunClient(gate.future, disconnectCalls);
      final op = factory.runOnStorage(profile, 'sleep 1');
      // Let the op reach the pooled client's runWithResult.
      await Future<void>.delayed(Duration.zero);

      factory.disconnectProfile(profile.id);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Evicted from the pool immediately — new callers dial fresh…
      expect(factory.hasLiveStorageClient(profile.id), isFalse);
      // …but the in-flight op must not be aborted.
      expect(client.isClosed, isFalse);
      expect(disconnectCalls, isEmpty);

      gate.complete();
      final result = await op;
      expect(result.exitCode, 0);

      // The client closes once the op has drained.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(disconnectCalls, [1]);
      await client.done;
      expect(client.isClosed, isTrue);
    },
  );

  test(
    'runTracked SFTP op survives disconnectProfile and closes after drain',
    () async {
      final gate = Completer<void>();
      final disconnectCalls = <int>[];
      late final _BlockingDisconnectClient client;
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return client;
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      client = _BlockingDisconnectClient(disconnectCalls);
      await factory.clientForStorage(profile);

      final op = factory.runTracked(profile.id, () async {
        await gate.future;
        return 'payload';
      });
      await Future<void>.delayed(Duration.zero);

      factory.disconnectProfile(profile.id);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(factory.hasLiveStorageClient(profile.id), isFalse);
      expect(disconnectCalls, isEmpty);

      gate.complete();
      await expectLater(op, completion('payload'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(disconnectCalls, [1]);
      await client.done;
    },
  );

  test('deferred close gives up after the drain timeout', () {
    fakeAsync((async) {
      final disconnectCalls = <int>[];
      late final _BlockingDisconnectClient client;
      final factory = SshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async {
          return client;
        },
      );

      const profile = SshProfile(
        id: 'p1',
        name: 'dev',
        host: 'example.com',
        username: 'alice',
      );

      client = _BlockingDisconnectClient(disconnectCalls);

      unawaited(
        factory.clientForStorage(profile).then((_) {
          // A stuck tracked op holds the profile "in flight" forever.
          unawaited(
            factory.runTracked(profile.id, () => Completer<String>().future),
          );
          factory.disconnectProfile(profile.id);
        }),
      );

      async.elapse(const Duration(milliseconds: 200));
      expect(factory.hasLiveStorageClient(profile.id), isFalse);
      expect(disconnectCalls, isEmpty);

      // Past the 5s drain cap the client closes even though the op is stuck.
      async.elapse(const Duration(seconds: 6));
      expect(disconnectCalls, [1]);
    });
  });

  test('close is not deferred when no ops are in flight', () async {
    final disconnectCalls = <int>[];
    late final _BlockingDisconnectClient client;
    final factory = SshClientFactory(
      credentialStore: InMemorySshCredentialStore(),
      knownHostRepository: InMemorySshKnownHostRepository(),
      connector: (profile, {timeout = const Duration(seconds: 10)}) async {
        return client;
      },
    );

    const profile = SshProfile(
      id: 'p1',
      name: 'dev',
      host: 'example.com',
      username: 'alice',
    );

    client = _BlockingDisconnectClient(disconnectCalls);
    await factory.clientForStorage(profile);
    factory.disconnectProfile(profile.id);
    await Future<void>.delayed(Duration.zero);
    expect(disconnectCalls, [1]);
    await client.done;
  });
}

class _ProbeFailClient extends SSHClient {
  _ProbeFailClient(this._shouldSucceed)
    : super(_FakeSSHSocket(), username: 'test');

  final bool Function() _shouldSucceed;

  @override
  Future<void> get authenticated => Future.value();

  @override
  Future<void> ping() async {
    if (!_shouldSucceed()) {
      throw StateError('keepalive failed');
    }
  }
}

class _InstantAuthClient extends SSHClient {
  _InstantAuthClient() : super(_FakeSSHSocket(), username: 'test');

  @override
  Future<void> get authenticated => Future.value();

  @override
  Future<void> ping() async {}
}

class _RecordingDisconnectClient extends SSHClient {
  _RecordingDisconnectClient(this._disconnected, this._profileId)
    : super(_FakeSSHSocket(), username: 'test');

  final List<String> _disconnected;
  final String _profileId;

  @override
  Future<void> get authenticated => Future.value();

  @override
  Future<void> ping() async {}

  @override
  Future<void> disconnect() async {
    _disconnected.add(_profileId);
    await close();
  }
}

class _DelayedAuthClient extends SSHClient {
  _DelayedAuthClient(Future<void> gate)
    : _gate = gate,
      super(_FakeSSHSocket(), username: 'test');

  final Future<void> _gate;

  @override
  Future<void> get authenticated => _gate;

  @override
  Future<void> ping() async {}
}

class _FailAuthClient extends SSHClient {
  _FailAuthClient() : super(_FakeSSHSocket(), username: 'test');

  @override
  Future<void> get authenticated =>
      Future<void>.error(StateError('authentication failed'));

  @override
  Future<void> ping() async {}
}

class _BlockingRunClient extends SSHClient {
  _BlockingRunClient(this._gate, this.disconnectCalls)
    : super(_FakeSSHSocket(), username: 'test');

  final Future<void> _gate;
  final List<int> disconnectCalls;
  void Function()? onPing;

  @override
  Future<void> get authenticated => Future.value();

  @override
  Future<void> ping() async {
    onPing?.call();
  }

  @override
  Future<SSHRunResult> runWithResult(
    String command, {
    bool runInPty = false,
    bool stdout = true,
    bool stderr = true,
    Map<String, String>? environment,
    List<int>? stdin,
  }) async {
    await _gate;
    return SSHRunResult(
      output: Uint8List(0),
      stdout: Uint8List(0),
      stderr: Uint8List(0),
      exitCode: 0,
      exitSignal: null,
    );
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls.add(1);
    await close();
  }
}

class _BlockingDisconnectClient extends SSHClient {
  _BlockingDisconnectClient(this.disconnectCalls)
    : super(_FakeSSHSocket(), username: 'test');

  final List<int> disconnectCalls;

  @override
  Future<void> get authenticated => Future.value();

  @override
  Future<void> ping() async {}

  @override
  Future<void> disconnect() async {
    disconnectCalls.add(1);
    await close();
  }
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
