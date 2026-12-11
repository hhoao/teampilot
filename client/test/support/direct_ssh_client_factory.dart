import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/services/connect/profile_connection_mapping.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/services/ssh/ssh_connection_events.dart';
import 'package:teampilot/services/ssh/ssh_connection_gate.dart'
    show SshIoGuard;
import 'package:teampilot/services/ssh/ssh_storage_io.dart';
import 'package:teampilot/services/ssh/ssh_transport_close.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_member_session.dart';
import 'package:teampilot/services/ssh/worker/ssh_worker_storage_types.dart';
import 'package:teampilot/utils/logging/logger.dart';

/// Direct dartssh2 dial for tests that assert on raw client behaviour.
///
/// Production never constructs this: [SshClientFactory] is worker-only. The
/// pooling and handshake rules below mirror what the worker does inside its
/// isolate, so higher-level tests can keep a synchronous fake client without
/// driving the worker message protocol.
typedef SshClientConnector =
    Future<SSHClient> Function(SshProfile profile, {Duration timeout});

final class DirectSshClientFactory extends SshClientFactory {
  DirectSshClientFactory({
    required SshCredentialStore credentialStore,
    required SshKnownHostRepository knownHostRepository,
    required this.connector,
    SshConnectionEvents? events,
    SshMemberReverseTunnelFactory? memberReverseTunnelFactory,
    SshDialTargetResolver? dialTargetResolver,
    SshIoGuard ioGuard = _noopIoGuard,
    Duration drainGracePeriod = const Duration(seconds: 5),
    int maxConcurrentHandshakes = 3,
  }) : events = events ?? SshConnectionEvents(),
       _ioGuard = ioGuard,
       _handshakeGate = _HandshakeGate(maxConcurrentHandshakes),
       super(
         credentialStore: credentialStore,
         knownHostRepository: knownHostRepository,
         events: events,
         memberReverseTunnelFactory: memberReverseTunnelFactory,
         dialTargetResolver: dialTargetResolver,
         ioGuard: ioGuard,
         drainGracePeriod: drainGracePeriod,
       );

  final SshClientConnector connector;
  final SshConnectionEvents events;
  final SshIoGuard _ioGuard;
  final _HandshakeGate _handshakeGate;
  final Map<String, _PooledConnection> _legacyPool = {};
  final Map<String, SftpClient> _legacySftpByProfile = {};
  final Map<String, int> _inFlight = {};
  final Set<SSHClient> _watchedClients = {};
  final Map<SSHClient, _ClientLifecycle> _clientLifecycle = {};
  final _poolChanges = StreamController<String>.broadcast();
  Future<void>? _closeFuture;

  @override
  Stream<String> get storagePoolChanges => _poolChanges.stream;

  @override
  bool hasLiveStorageClient(String profileId) {
    final cached = _legacyPool[profileId];
    return cached != null && !cached.client.isClosed && cached.readyCompleted;
  }

  void _notifyPoolChange(String profileId) {
    if (!_poolChanges.isClosed) _poolChanges.add(profileId);
  }

  @override
  Future<SshWorkerMemberTransport> openMemberTransport(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    _ioGuard(profile.id);
    final client = await createMemberClient(profile, timeout: timeout);
    await client.authenticated;
    return _GuardedMemberTransport(
      ioGuard: _ioGuard,
      inner: SshWorkerDirectMemberTransport(
        client: client,
        closeTransport: () async {
          prepareClientClose(
            client,
            reason: SshTransportCloseReason.memberSessionClosed,
          );
          await _disconnectQuietly(client);
        },
      ),
    );
  }

  @override
  Future<void> ensureStorageConnected(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
    bool probeCached = true,
  }) async {
    await clientForStorage(profile, timeout: timeout, probeCached: probeCached);
  }

  @override
  Future<SSHRunResult> runOnStorage(
    SshProfile profile,
    String command, {
    Duration timeout = SshStorageIo.ioTimeout,
    bool stderr = true,
  }) => _tracked(profile.id, () async {
    final client = await clientForStorage(profile);
    try {
      return await SshStorageIo.awaitOrThrow(
        client.runWithResult(command, stderr: stderr),
        timeout: timeout,
        operation: 'storage exec',
      );
    } on TimeoutException {
      _evictLegacyProfile(
        profile.id,
        closePooled: true,
        reason: SshTransportCloseReason.commandTimeout,
      );
      rethrow;
    }
  });

  @override
  Future<SSHRunResult> runOnStorageWithStdin(
    SshProfile profile,
    String command, {
    required List<int> stdin,
    Duration timeout = SshStorageIo.provisionPhaseTimeout,
    bool stderr = true,
  }) {
    if (utf8.encode(command).length > SshClientFactory.maxExecCommandBytes) {
      throw StateError(
        'storage exec command exceeds '
        '${SshClientFactory.maxExecCommandBytes} bytes',
      );
    }
    return _tracked(profile.id, () async {
      final client = await clientForStorage(profile);
      try {
        return await SshStorageIo.awaitOrThrow(
          client.runWithResult(command, stderr: stderr, stdin: stdin),
          timeout: timeout,
          operation: 'storage exec stdin',
        );
      } on TimeoutException {
        _evictLegacyProfile(
          profile.id,
          closePooled: true,
          reason: SshTransportCloseReason.commandTimeout,
        );
        rethrow;
      }
    });
  }

  @override
  Future<T> runTracked<T>(String profileId, Future<T> Function() operation) =>
      _tracked(profileId, operation);

  Future<T> _tracked<T>(
    String profileId,
    Future<T> Function() operation,
  ) async {
    _inFlight[profileId] = (_inFlight[profileId] ?? 0) + 1;
    try {
      return await operation();
    } finally {
      final remaining = (_inFlight[profileId] ?? 1) - 1;
      if (remaining <= 0) {
        _inFlight.remove(profileId);
      } else {
        _inFlight[profileId] = remaining;
      }
    }
  }

  void prepareClientClose(
    SSHClient client, {
    required SshTransportCloseReason reason,
  }) {
    _clientLifecycle[client]?.pendingLocalCloseReason = reason;
  }

  @override
  void disconnectStorage(
    String profileId, {
    SshTransportCloseReason reason = SshTransportCloseReason.transportError,
  }) {}

  @override
  void disconnectProfile(
    String profileId, {
    SshTransportCloseReason reason = SshTransportCloseReason.userDisconnect,
  }) {
    _evictLegacyProfile(profileId, closePooled: true, reason: reason);
  }

  void _evictLegacyProfile(
    String profileId, {
    required bool closePooled,
    SshTransportCloseReason? reason,
  }) {
    _legacySftpByProfile.remove(profileId);
    final cached = _legacyPool.remove(profileId);
    final wasLive = cached != null && cached.readyCompleted;
    if (closePooled && cached != null && !cached.client.isClosed) {
      final lifecycle = _clientLifecycle[cached.client];
      if (lifecycle != null && reason != null) {
        lifecycle.pendingLocalCloseReason = reason;
      }
      final inFlight = _inFlight[profileId] ?? 0;
      if (inFlight > 0) {
        appLogger.i(
          '[ssh] deferring close profile=$profileId inFlight=$inFlight',
        );
        unawaited(
          _closeWhenDrained(profileId, cached.client, drainGracePeriod),
        );
      } else {
        unawaited(_disconnectQuietly(cached.client));
      }
    }
    if (wasLive) {
      _notifyPoolChange(profileId);
    }
  }

  static const _drainPollInterval = Duration(milliseconds: 50);

  Future<void> _closeWhenDrained(
    String profileId,
    SSHClient client,
    Duration timeout,
  ) async {
    await _waitForTrackedOperations(profileId, timeout);
    if (!client.isClosed) await _disconnectQuietly(client);
  }

  Future<void> _waitForTrackedOperations(
    String profileId,
    Duration timeout,
  ) async {
    var pollsLeft = timeout.inMilliseconds ~/ _drainPollInterval.inMilliseconds;
    while ((_inFlight[profileId] ?? 0) > 0 && pollsLeft > 0) {
      await Future<void>.delayed(_drainPollInterval);
      pollsLeft--;
    }
  }

  Future<void> _disconnectQuietly(SSHClient client) async {
    try {
      await client.disconnect();
    } on Object {
      // Channel teardown can race with dartssh2's close propagation.
    }
  }

  void _attachTransportLifecycle(
    String profileId,
    SSHClient client,
    SshTransportPlane plane,
  ) {
    if (!_watchedClients.add(client)) return;
    _clientLifecycle[client] = _ClientLifecycle(
      profileId: profileId,
      plane: plane,
    );
    client.done.then(
      (_) => _onClientDone(client, null, StackTrace.empty),
      onError: (Object error) =>
          _onClientDone(client, error, StackTrace.current),
    );
  }

  void _onClientDone(SSHClient client, Object? error, StackTrace stackTrace) {
    final lifecycle = _clientLifecycle.remove(client);
    _watchedClients.remove(client);
    if (lifecycle == null) return;

    final reason =
        lifecycle.pendingLocalCloseReason ??
        (error != null
            ? SshTransportCloseReason.transportError
            : SshTransportCloseReason.remotePeerClosed);

    if (lifecycle.plane == SshTransportPlane.storage) {
      final cached = _legacyPool[lifecycle.profileId];
      if (cached != null && identical(cached.client, client)) {
        _evictLegacyProfile(lifecycle.profileId, closePooled: false);
      }
    }

    events.onTransportClosed?.call(
      lifecycle.profileId,
      SshTransportClosed(reason: reason, plane: lifecycle.plane, cause: error),
      stackTrace,
    );
  }

  @override
  void disconnectAll({
    SshTransportCloseReason reason = SshTransportCloseReason.disconnectAll,
  }) {
    for (final profileId in _legacyPool.keys.toList()) {
      _evictLegacyProfile(profileId, closePooled: true, reason: reason);
    }
    _legacySftpByProfile.clear();
    super.disconnectAll(reason: reason);
  }

  @override
  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    disconnectAll();
    await _poolChanges.close();
    await super.close();
  }

  Future<SSHClient> createEphemeralClient(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final key = profile.id;
    await _handshakeGate.acquire(key);
    try {
      final client = await connector(profile, timeout: timeout);
      _releaseGateWhenSettled(key, client);
      return client;
    } on Object {
      _handshakeGate.release(key);
      rethrow;
    }
  }

  Future<SSHClient> createMemberClient(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
  }) => _connectClient(
    profile,
    plane: SshTransportPlane.member,
    timeout: timeout,
  );

  Future<SSHClient> createClient(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
  }) => _connectClient(
    profile,
    plane: SshTransportPlane.member,
    timeout: timeout,
  );

  Future<SSHClient> _connectClient(
    SshProfile profile, {
    required SshTransportPlane plane,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final key = profile.id;
    await _handshakeGate.acquire(key);
    final SSHClient client;
    try {
      client = await connector(profile, timeout: timeout);
    } on Object {
      _handshakeGate.release(key);
      rethrow;
    }
    _releaseGateWhenSettled(key, client);
    _attachTransportLifecycle(profile.id, client, plane);
    return client;
  }

  void _releaseGateWhenSettled(String key, SSHClient client) {
    client.authenticated
        .then<void>((_) {}, onError: (_) {})
        .whenComplete(() => _handshakeGate.release(key));
  }

  Future<SSHClient> clientForStorage(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
    bool probeCached = true,
  }) async {
    final generation = planGenerationOf(profile);
    final cached = _legacyPool[profile.id];
    if (cached != null) {
      if (cached.client.isClosed) {
        _legacyPool.remove(profile.id);
        _legacySftpByProfile.remove(profile.id);
      } else if (cached.generation == generation) {
        await cached.ready;
        final inFlight = _inFlight[profile.id] ?? 0;
        final skipProbe = !probeCached || inFlight > 0;
        if (skipProbe || await _probeStorageClient(cached.client)) {
          return cached.client;
        }
        if ((_inFlight[profile.id] ?? 0) > 0) {
          return cached.client;
        }
        _evictLegacyProfile(
          profile.id,
          closePooled: true,
          reason: SshTransportCloseReason.transportError,
        );
      } else {
        _evictLegacyProfile(
          profile.id,
          closePooled: true,
          reason: SshTransportCloseReason.profileInvalidated,
        );
      }
    }

    final SSHClient client = await _connectClient(
      profile,
      plane: SshTransportPlane.storage,
      timeout: timeout,
    );
    final ready = client.authenticated;
    final pooled = _PooledConnection(
      client: client,
      generation: generation,
      ready: ready,
    );
    _legacyPool[profile.id] = pooled;
    try {
      await ready;
      pooled.readyCompleted = true;
      _notifyPoolChange(profile.id);
    } on Object catch (error, stackTrace) {
      _evictLegacyProfile(
        profile.id,
        closePooled: true,
        reason: SshTransportCloseReason.authFailed,
      );
      Error.throwWithStackTrace(error, stackTrace);
    }
    return client;
  }

  Future<bool> _probeStorageClient(SSHClient client) async {
    if (client.isClosed) return false;
    try {
      await SshStorageIo.awaitOrThrow(
        client.ping(),
        timeout: SshStorageIo.probeTimeout,
        operation: 'storage keepalive probe',
      );
      return true;
    } on Object {
      return false;
    }
  }

  Future<SftpClient> sftpFor(SshProfile profile) async {
    final cached = _legacySftpByProfile[profile.id];
    if (cached != null) {
      try {
        await SshStorageIo.awaitOrThrow(
          cached.absolute('.'),
          timeout: SshStorageIo.probeTimeout,
          operation: 'sftp liveness probe',
        );
        return cached;
      } on Object {
        _legacySftpByProfile.remove(profile.id);
      }
    }
    return _openSftp(profile);
  }

  Future<SftpClient> _openSftp(SshProfile profile) async {
    final client = await clientForStorage(profile);
    try {
      final sftp = await SshStorageIo.awaitOrThrow(
        client.sftp(),
        timeout: SshStorageIo.ioTimeout,
        operation: 'sftp open',
      );
      _legacySftpByProfile[profile.id] = sftp;
      return sftp;
    } on Object {
      _evictLegacyProfile(
        profile.id,
        closePooled: true,
        reason: SshTransportCloseReason.transportError,
      );
      rethrow;
    }
  }
}

void _noopIoGuard(String profileId) {}

final class _ClientLifecycle {
  _ClientLifecycle({required this.profileId, required this.plane});

  final String profileId;
  final SshTransportPlane plane;
  SshTransportCloseReason? pendingLocalCloseReason;
}

final class _PooledConnection {
  _PooledConnection({
    required this.client,
    required this.generation,
    required this.ready,
  });

  final SSHClient client;
  final int generation;
  final Future<void> ready;
  bool readyCompleted = false;
}

/// Bounds unauthenticated handshakes per dial target.
final class _HandshakeGate {
  _HandshakeGate(this.maxConcurrent);

  final int maxConcurrent;
  final Map<String, int> _active = {};
  final Map<String, Queue<Completer<void>>> _waiting = {};

  Future<void> acquire(String key) {
    final active = _active[key] ?? 0;
    if (active < maxConcurrent) {
      _active[key] = active + 1;
      return Future.value();
    }
    final waiter = Completer<void>();
    _waiting.putIfAbsent(key, Queue<Completer<void>>.new).add(waiter);
    return waiter.future;
  }

  void release(String key) {
    final queue = _waiting[key];
    if (queue != null && queue.isNotEmpty) {
      queue.removeFirst().complete();
      return;
    }
    final active = (_active[key] ?? 1) - 1;
    if (active <= 0) {
      _active.remove(key);
      _waiting.remove(key);
    } else {
      _active[key] = active;
    }
  }
}

final class _GuardedMemberTransport implements SshWorkerMemberTransport {
  _GuardedMemberTransport({required this.ioGuard, required this.inner});

  final SshIoGuard ioGuard;
  final SshWorkerMemberTransport inner;

  @override
  Future<void> open(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    ioGuard(profile.id);
    await inner.open(profile, timeout: timeout);
  }

  @override
  Future<SshWorkerRunResult> run(String command, {bool stderr = true}) =>
      inner.run(command, stderr: stderr);

  @override
  Future<SshWorkerExecChannel> startProcess(String command) =>
      inner.startProcess(command);

  @override
  Future<SshWorkerPtyChannel> openPty({
    String? command,
    required int columns,
    required int rows,
    Map<String, String>? environment,
  }) => inner.openPty(
    command: command,
    columns: columns,
    rows: rows,
    environment: environment,
  );

  @override
  Future<void> close() => inner.close();
}
