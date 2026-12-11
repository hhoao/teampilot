import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../repositories/ssh_credential_store.dart';
import '../../repositories/ssh_known_host_repository.dart';
import '../connect/profile_connection_mapping.dart';
import '../host/process_run_handle.dart';
import '../chat/team_bus/remote/reverse_tunnel.dart';
import 'ssh_connection_events.dart';
import 'ssh_connection_gate.dart' show SshIoGuard;
import 'ssh_client_factory_support.dart';
import 'ssh_credentials_resolver.dart';
import 'ssh_forward_channel.dart';
import 'ssh_storage_io.dart';
import 'ssh_transport_close.dart';
import 'worker/ssh_worker_auth_bridge.dart';
import 'worker/ssh_worker_member_session.dart';
import 'worker/ssh_worker_forward_proxy.dart';
import 'worker/ssh_profile_worker_manager.dart';
import 'worker/ssh_worker_protocol.dart';
import 'worker/ssh_worker_storage_client.dart';
import 'worker/ssh_worker_storage_types.dart';

export 'worker/ssh_worker_auth_bridge.dart'
    show HostKeyPromptInfo, SshHostKeyTrustPolicy;
export 'ssh_forward_channel.dart' show SshForwardByteChannel;

part 'ssh_client_factory_storage.dart';
part 'ssh_client_factory_narrow_operations.dart';

typedef SshMemberReverseTunnelFactory =
    ReverseTunnel Function(SshProfile profile, {required String bindHost});

/// Returns the actual socket target for [profile], or null to use the
/// stored host/port. Relay-paired profiles route through this while a
/// loopback tunnel lives.
typedef SshDialTargetResolver =
    Future<({InternetAddress address, int port})?> Function(SshProfile profile);

class SshClientFactory {
  SshClientFactory({
    required SshCredentialStore credentialStore,
    required SshKnownHostRepository knownHostRepository,
    SshConnectionEvents? events,
    Future<bool> Function(HostKeyPromptInfo)? onHostKeyPrompt,
    void Function(String storageKey, String fingerprintHex)? onHostKeyPersist,
    SshMemberReverseTunnelFactory? memberReverseTunnelFactory,
    SshDialTargetResolver? dialTargetResolver,
    VaultCredentialReader? vaultCredentials,
    SshVaultEntryIdResolver? vaultEntryIdFor,
    SshWorkerAuthBridge? workerAuthBridge,
    SshProfileWorkerManager? workerManager,
    SshIoGuard ioGuard = _noopIoGuard,
    this.drainGracePeriod = const Duration(seconds: 5),
    this.storageProbeInterval = const Duration(seconds: 15),
  }) : _credentialStore = credentialStore,
       _knownHostRepository = knownHostRepository,
       _events = events ?? SshConnectionEvents(),
       _onHostKeyPrompt = onHostKeyPrompt,
       _onHostKeyPersist = onHostKeyPersist,
       _dialTargetResolver = dialTargetResolver,
       _workerAuthBridge =
           workerAuthBridge ??
           SshWorkerAuthBridge(
             credentialStore: credentialStore,
             knownHostRepository: knownHostRepository,
             onHostKeyPrompt: onHostKeyPrompt,
             onHostKeyPersist: onHostKeyPersist,
             dialTargetResolver: dialTargetResolver,
             vault: vaultCredentials,
             vaultEntryIdFor: vaultEntryIdFor,
           ),
       _memberReverseTunnelFactory = memberReverseTunnelFactory,
       _ioGuard = ioGuard {
    final resolvedWorkerManager =
        workerManager ??
        SshProfileWorkerManager(authChallengeHandlerFor: workerAuthHandlerFor);
    this.workerManager = resolvedWorkerManager;
    _workerEventsSubscription = resolvedWorkerManager.events.listen(
      _onWorkerManagerEvent,
    );
    _workerStoragePool = _SshWorkerStoragePool(
      manager: resolvedWorkerManager,
      probeInterval: storageProbeInterval,
      resolveDialTarget: resolveWorkerDialTarget,
      waitForDrain: (profileId) =>
          _waitForTrackedOperations(profileId, drainGracePeriod),
      isBusy: (profileId) => (_inFlight[profileId] ?? 0) > 0,
      onPoolChanged: _notifyPoolChange,
      onTransportClosed: (profileId, reason, stackTrace) {
        _events.onTransportClosed?.call(
          profileId,
          SshTransportClosed(reason: reason, plane: SshTransportPlane.storage),
          stackTrace,
        );
      },
    );
  }

  /// Maximum time an evicted storage connection remains available to
  /// operations that already borrowed it.
  final Duration drainGracePeriod;

  /// How often a cached storage lease is probed before reuse. Overridable in
  /// tests so probe behavior can be exercised without waiting out the window.
  final Duration storageProbeInterval;

  /// Read-only I/O permission check owned by the supervisor. The pool never
  /// writes dial state; it only asks whether I/O is currently allowed.
  final SshIoGuard _ioGuard;

  final SshCredentialStore _credentialStore;
  final SshKnownHostRepository _knownHostRepository;
  final SshConnectionEvents _events;
  final Future<bool> Function(HostKeyPromptInfo)? _onHostKeyPrompt;
  final void Function(String storageKey, String fingerprintHex)?
  _onHostKeyPersist;
  final SshDialTargetResolver? _dialTargetResolver;
  final SshWorkerAuthBridge _workerAuthBridge;
  final SshMemberReverseTunnelFactory? _memberReverseTunnelFactory;
  final Map<String, int> _inFlight = {};
  late final _SshWorkerStoragePool _workerStoragePool;
  late final SshProfileWorkerManager workerManager;
  late final StreamSubscription<SshProfileWorkerManagerEvent>
  _workerEventsSubscription;
  final _poolChanges = StreamController<String>.broadcast();
  Future<void>? _closeFuture;

  /// Creates the UI-isolate auth handler for one profile worker generation.
  SshWorkerAuthChallengeHandler workerAuthHandlerFor(SshProfile profile) {
    return _workerAuthBridge.handlerFor(profile);
  }

  /// Snapshots the current relay/direct target for a new worker generation.
  ///
  /// Callers must invoke this immediately before connecting that generation so
  /// a recreated relay tunnel is never inherited from an older worker.
  Future<SshWorkerDialTarget> resolveWorkerDialTarget(SshProfile profile) {
    return _workerAuthBridge.dialTargetFor(profile);
  }

  bool hasLiveStorageClient(String profileId) =>
      _workerStoragePool.hasLiveClient(profileId);

  Stream<String> get storagePoolChanges => _poolChanges.stream;

  void _notifyPoolChange(String profileId) {
    if (!_poolChanges.isClosed) _poolChanges.add(profileId);
  }

  void _onWorkerManagerEvent(SshProfileWorkerManagerEvent envelope) {
    if (!workerManager.isCurrentGeneration(
      envelope.profileId,
      envelope.generation,
    )) {
      return;
    }
    final event = envelope.event;
    if (event.kind != SshWorkerEventKind.transportClose ||
        event.plane == null ||
        event.reason == null) {
      return;
    }
    _events.onTransportClosed?.call(
      envelope.profileId,
      SshTransportClosed(reason: event.reason!, plane: event.plane!),
      StackTrace.current,
    );
  }

  /// Pooled worker storage-plane client for [profile] (SFTP / file I/O only).
  ///
  /// Interactive session work (PTY, reverse bus tunnels, exec probes) must use
  /// [openMemberTransport] via [SshMemberSession.open] instead.
  ///
  /// Reuses a pooled client only after a short keepalive probe so half-dead
  /// sockets (FIN not yet observed) are rebuilt instead of hanging callers.
  Future<SshWorkerStorageClient> storageFor(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
    bool probeCached = true,
  }) async {
    _ioGuard(profile.id);
    return _workerStoragePool.clientFor(
      profile,
      timeout: timeout,
      probeCached: probeCached,
    );
  }

  /// Opens a primitive-only member transport backed by the profile worker.
  Future<SshWorkerMemberTransport> openMemberTransport(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    _ioGuard(profile.id);
    final lease = await workerManager.acquire(profile);
    try {
      final target = await resolveWorkerDialTarget(profile);
      return _GuardedMemberTransport(
        ioGuard: _ioGuard,
        inner: SshWorkerLeaseMemberTransport(lease: lease, target: target),
      );
    } on Object {
      await lease.release();
      rethrow;
    }
  }

  /// Ensures the profile worker storage plane is connected without exposing
  /// its facade to callers that only need a readiness check.
  ///
  Future<void> ensureStorageConnected(
    SshProfile profile, {
    Duration timeout = const Duration(seconds: 10),
    bool probeCached = true,
  }) async {
    await storageFor(profile, timeout: timeout, probeCached: probeCached);
  }

  /// Runs [command] on the storage-plane client with an I/O timeout.
  ///
  /// On timeout the pooled worker is evicted so the next caller rebuilds.
  Future<SSHRunResult> runOnStorage(
    SshProfile profile,
    String command, {
    Duration timeout = SshStorageIo.ioTimeout,
    bool stderr = true,
  }) => _tracked(profile.id, () async {
    try {
      final result = await (await storageFor(
        profile,
        timeout: timeout,
      )).run(command, stderr: stderr, timeout: timeout);
      return _toSshRunResult(result);
    } on SshWorkerTransportException catch (error) {
      if (error.code == 'command_timeout') {
        throw TimeoutException('storage exec', timeout);
      }
      if (error.code != 'transport_timeout') rethrow;
      // The worker stopped answering: rebuild the lease, but as a command-scoped
      // fault so home state, monitor and gate stay up.
      _workerStoragePool.disconnectStorage(
        profile.id,
        reason: SshTransportCloseReason.commandTimeout,
      );
      throw TimeoutException('storage exec', timeout);
    }
  });

  /// Rejects exec argv longer than this so large payloads go on stdin.
  static const maxExecCommandBytes = 1024;

  /// Runs [command] on the storage plane, writing [stdin] then closing it.
  Future<SSHRunResult> runOnStorageWithStdin(
    SshProfile profile,
    String command, {
    required List<int> stdin,
    Duration timeout = SshStorageIo.provisionPhaseTimeout,
    bool stderr = true,
  }) {
    if (utf8.encode(command).length > maxExecCommandBytes) {
      throw StateError(
        'storage exec command exceeds $maxExecCommandBytes bytes',
      );
    }
    return _tracked(profile.id, () async {
      try {
        final result = await (await storageFor(profile, timeout: timeout)).run(
          command,
          stderr: stderr,
          stdin: Uint8List.fromList(stdin),
          timeout: timeout,
        );
        return _toSshRunResult(result);
      } on SshWorkerTransportException catch (error) {
        if (error.code == 'command_timeout') {
          throw TimeoutException('storage exec stdin', timeout);
        }
        if (error.code != 'transport_timeout') rethrow;
        // Same command-scoped classification as the non-stdin path: the stdin
        // exec may have retired the plane, but the fault stays retryable.
        _workerStoragePool.disconnectStorage(
          profile.id,
          reason: SshTransportCloseReason.commandTimeout,
        );
        throw TimeoutException('storage exec stdin', timeout);
      }
    });
  }

  SSHRunResult _toSshRunResult(SshWorkerRunResult result) {
    // The worker DTO intentionally keeps stdout and stderr separate and cannot
    // represent dartssh2's arrival-order interleaving. Preserve both captures;
    // compatibility `output` is therefore defined as stdout followed by stderr.
    final output =
        (BytesBuilder(copy: false)
              ..add(result.stdout)
              ..add(result.stderr))
            .takeBytes();
    final signal = result.signalName;
    return SSHRunResult(
      output: output,
      stdout: result.stdout,
      stderr: result.stderr,
      exitCode: result.exitCode,
      exitSignal: signal == null
          ? null
          : SSHSessionExitSignal(
              signalName: signal,
              coreDumped: false,
              errorMessage: '',
              languageTag: '',
            ),
    );
  }

  /// Tracks a storage operation so an evicted client is not closed underneath
  /// an SFTP channel or storage exec that is already using it.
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

  static const _drainPollInterval = Duration(milliseconds: 50);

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

  void disconnectStorage(
    String profileId, {
    SshTransportCloseReason reason = SshTransportCloseReason.transportError,
  }) {
    _workerStoragePool.disconnectStorage(profileId, reason: reason);
  }

  void disconnectProfile(
    String profileId, {
    SshTransportCloseReason reason = SshTransportCloseReason.userDisconnect,
  }) {
    _workerStoragePool.disconnectProfile(profileId, reason: reason);
  }

  void disconnectAll({
    SshTransportCloseReason reason = SshTransportCloseReason.disconnectAll,
  }) {
    _workerStoragePool.disconnectAll(reason: reason);
  }

  /// Stops factory listeners before closing every worker generation.
  ///
  /// App shutdown invokes this only after terminal, member, and storage
  /// producers have stopped issuing requests.
  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    disconnectAll();
    await _workerEventsSubscription.cancel();
    await workerManager.close();
    await _poolChanges.close();
  }

  /// One-off connectivity check using form credentials without persisting the
  /// profile or touching the shared connection pool.
  Future<void> testConnection(
    SshProfile profile, {
    String? password,
    String? privateKey,
    String? privateKeyPassphrase,
  }) async {
    final store = SshCredentialOverrideStore(
      base: _credentialStore,
      profileId: profile.id,
      password: password,
      privateKey: privateKey,
      privateKeyPassphrase: privateKeyPassphrase,
    );
    final bridge = SshWorkerAuthBridge(
      credentialStore: store,
      knownHostRepository: _knownHostRepository,
      onHostKeyPrompt: _onHostKeyPrompt,
      onHostKeyPersist: _onHostKeyPersist,
      dialTargetResolver: _dialTargetResolver,
    );
    final ephemeral = SshClientFactory(
      credentialStore: store,
      knownHostRepository: _knownHostRepository,
      onHostKeyPrompt: _onHostKeyPrompt,
      onHostKeyPersist: _onHostKeyPersist,
      dialTargetResolver: _dialTargetResolver,
      workerAuthBridge: bridge,
      workerManager: workerManager.detached(
        authChallengeHandlerFor: bridge.handlerFor,
      ),
    );
    try {
      await ephemeral.ensureStorageConnected(profile);
    } finally {
      await ephemeral.close();
    }
  }

  /// Canonical host-key identity for storage/UI.
  ///
  /// TerminalStudio dartssh2 (≥2.18) passes UTF-8 bytes of an OpenSSH-style
  /// `SHA256:<base64>` fingerprint. Older forks passed a raw digest; those
  /// remain hex-colon encoded for compatibility.
  static String fingerprintIdentity(Uint8List fingerprint) {
    return SshWorkerAuthBridge.fingerprintIdentity(fingerprint);
  }

  static String fingerprintToHex(Uint8List fingerprint) =>
      SshWorkerAuthBridge.fingerprintToHex(fingerprint);

  static String fingerprintToBase64(Uint8List fingerprint) =>
      SshWorkerAuthBridge.fingerprintToBase64(fingerprint);
}

/// Wraps a member transport so the supervisor-owned I/O guard is consulted on
/// the actual dial (`open`), not just the lease acquisition.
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

/// Default for pure pool consumers that have no supervisor-owned gate (tests,
/// one-off probes). Never blocks I/O; production injects the supervisor guard.
void _noopIoGuard(String profileId) {}
