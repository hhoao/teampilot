import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../repositories/ssh_credential_store.dart';
import '../../repositories/ssh_known_host_repository.dart';
import '../../services/connect/home_ssh_jump_tunnel.dart';
import '../../services/connect/paired_relay_tunnel_registry.dart';
import '../../services/ssh/ssh_client_factory.dart';
import '../../services/ssh/ssh_connection_events.dart';
import '../../services/ssh/ssh_connection_gate.dart';
import '../../services/ssh/worker/ssh_profile_worker_manager.dart';
import '../../services/ssh/worker/ssh_worker_auth_bridge.dart';
import '../../services/ssh/worker/ssh_worker_entry.dart';
import '../../services/ssh/worker/ssh_worker_metrics.dart';
import '../../services/vault/credential_capture.dart';
import '../../services/vault/vault_access.dart';
import '../../utils/logging/logger.dart';
import '../../widgets/ssh/ssh_host_key_prompt_dialog.dart';

/// The device-local SSH transport stack: the paired relay tunnel registry,
/// known-host storage, connection events/gate, the worker-backed
/// [SshClientFactory], and the shared recovery waiter.
typedef SshPlaneWiring = ({
  SshKnownHostRepository sshKnownHosts,
  SshConnectionEvents sshConnectionEvents,
  SshClientFactory sshClientFactory,
  SshConnectionGate connectivityGate,
  PairedRelayTunnelRegistry pairedRelayTunnels,
  Future<bool> Function(Object error) waitForSshProfileRecovery,
});

/// Builds the SSH transport plane. Secrets stay on the device vault via
/// [sshCredentialStore] and [vaultAccess]; only the profile catalog follows
/// the home plane, so this runs before the home-plane identity is resolved.
SshPlaneWiring wireSshTransport({
  required SshCredentialStore sshCredentialStore,
  required SharedPreferences preferences,
  required VaultAccess vaultAccess,
  required VaultCredentialCapture vaultCredentialCapture,
  SshProfile? Function()? homeProfile,
}) {
  // Relay tunnels for paired (QR) SSH profiles: while a tunnel lives, every
  // dial for that profile rides the loopback port instead of the stored host.
  final pairedRelayTunnels = PairedRelayTunnelRegistry(
    credentialStore: sshCredentialStore,
    vault: vaultAccess,
  );

  // Direct reachability probe (short timeout): a workload host this device can
  // reach dials directly; only an unreachable one is routed through the home.
  // Lazy at dial time, after the home identity is resolved. Results are cached
  // briefly because the probe sits in front of every dial: a reachable answer is
  // stable (same LAN), while an unreachable one is retried sooner so a network
  // change is noticed without waiting for the dial itself to fail.
  final reachability = <String, ({bool ok, DateTime at})>{};
  const reachableTtl = Duration(seconds: 60);
  const unreachableTtl = Duration(seconds: 10);
  Future<bool> probeHost(String host, int port) async {
    final key = '$host:$port';
    final now = DateTime.now();
    final cached = reachability[key];
    if (cached != null) {
      final ttl = cached.ok ? reachableTtl : unreachableTtl;
      if (now.difference(cached.at) < ttl) return cached.ok;
    }
    var ok = false;
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(milliseconds: 250),
      );
      socket.destroy();
      ok = true;
    } on Object {
      ok = false;
    }
    reachability[key] = (ok: ok, at: now);
    return ok;
  }

  // Late-bound: the factory is created below, but the resolver it drives must
  // open SSH-jump tunnels through the home on demand.
  SshClientFactory? clientFactoryRef;
  final jumpTunnels = <String, HomeSshJumpTunnel>{};

  Future<({InternetAddress address, int port})?> openHomeJumpTunnel(
    SshProfile workload,
  ) async {
    final home = homeProfile?.call();
    final factory = clientFactoryRef;
    if (home == null || factory == null) {
      appLogger.w(
        '[home-jump] skip jump for ${workload.id}: '
        'home=${home?.id ?? "null"} factory=${factory != null}',
      );
      return null;
    }
    final existing = jumpTunnels[workload.id];
    if (existing != null && !existing.isClosed) {
      return (address: existing.address, port: existing.port);
    }
    final tunnel = HomeSshJumpTunnel(
      open: (host, port) => factory.openForwardChannel(home, host, port),
    );
    await tunnel.start(workload.host, workload.port);
    jumpTunnels[workload.id] = tunnel;
    return (address: tunnel.address, port: tunnel.port);
  }

  Future<({InternetAddress address, int port})?> resolveDialTarget(
    SshProfile profile,
  ) async {
    final home = homeProfile?.call();
    final result = await resolveWorkloadDialTarget(
      profile: profile,
      tunnels: pairedRelayTunnels,
      home: home,
      reachable: probeHost,
      viaHomeJump: openHomeJumpTunnel,
    );
    appLogger.i(
      '[home-jump] dialTarget profile=${profile.id} '
      'host=${profile.host}:${profile.port} '
      'paired=${profile.pairedDesktopId ?? "-"} '
      'home=${home?.id ?? "-"} homeRelay=${home?.relayUrl ?? "-"} '
      'factory=${clientFactoryRef != null} '
      '=> ${result == null ? "DIRECT" : "TUNNEL ${result.address.address}:${result.port}"}',
    );
    return result;
  }

  final sshKnownHostRepo = SharedPrefsSshKnownHostRepository(preferences);
  final sshConnectionEvents = SshConnectionEvents();
  // Shared home-plane catalog rows cannot carry a vault reference; the device
  // vault entry is owned by the profile id instead. Resolve it at connect time
  // so a row created on the plane still finds the secret this device saved.
  // Without this, "test connection" (which resolves the owner entry in the
  // editor) succeeds while the durable connect gets an empty password.
  Future<String?> sshVaultEntryIdFor(String profileId) async {
    try {
      await vaultAccess.tryAutoUnlock();
      final entry = await vaultCredentialCapture.findOwner(
        vaultOwnerKindSshProfile,
        profileId,
      );
      final entryId = (entry?.id ?? '').trim();
      return entryId.isEmpty ? null : entryId;
    } on Object {
      return null;
    }
  }

  final sshWorkerAuthBridge = SshWorkerAuthBridge(
    credentialStore: sshCredentialStore,
    knownHostRepository: sshKnownHostRepo,
    onHostKeyPrompt: showSshHostKeyPrompt,
    dialTargetResolver: resolveDialTarget,
    vault: (entryId, field) => vaultAccess.functionalField(entryId, field),
    vaultEntryIdFor: sshVaultEntryIdFor,
  );
  const sshWorkerCaptureMode = String.fromEnvironment(
    'SSH_WORKER_CAPTURE_MODE',
    defaultValue: 'worker',
  );
  final sshWorkerMetrics =
      bool.fromEnvironment('SSH_WORKER_METRICS', defaultValue: false)
      ? SshWorkerMetrics(enabled: true, logDiagnostic: appLogger.i)
      : null;
  final sshWorkerLauncher = sshWorkerCaptureMode == 'direct'
      ? DirectSshWorkerLauncher()
      : const IsolateSshWorkerLauncher();
  final sshProfileWorkerManager = SshProfileWorkerManager(
    launcher: sshWorkerLauncher,
    authChallengeHandlerFor: sshWorkerAuthBridge.handlerFor,
    metrics: sshWorkerMetrics,
  );
  // One app-level gate, owned by the connectivity supervisor. The pure pool
  // only receives its read-only `beforeIo` guard; every state write goes
  // through the supervisor (or its owned coordinator).
  final sshConnectivityGate = SshConnectionGate();
  final sshClientFactory = SshClientFactory(
    credentialStore: sshCredentialStore,
    knownHostRepository: sshKnownHostRepo,
    events: sshConnectionEvents,
    onHostKeyPrompt: showSshHostKeyPrompt,
    dialTargetResolver: resolveDialTarget,
    vaultCredentials: (entryId, field) =>
        vaultAccess.functionalField(entryId, field),
    vaultEntryIdFor: sshVaultEntryIdFor,
    workerAuthBridge: sshWorkerAuthBridge,
    workerManager: sshProfileWorkerManager,
    ioGuard: sshConnectivityGate.beforeIo,
  );
  clientFactoryRef = sshClientFactory;

  /// Waits for the single connection driver to bring [SshProfileDownException]
  /// profiles back up. Consumers use this instead of polling with their own
  /// backoff.
  Future<bool> waitForSshProfileRecovery(Object error) async {
    if (error is! SshProfileDownException) return false;
    await sshConnectivityGate.waitUntilUp(error.profileId);
    return true;
  }

  return (
    sshKnownHosts: sshKnownHostRepo,
    sshConnectionEvents: sshConnectionEvents,
    sshClientFactory: sshClientFactory,
    connectivityGate: sshConnectivityGate,
    pairedRelayTunnels: pairedRelayTunnels,
    waitForSshProfileRecovery: waitForSshProfileRecovery,
  );
}
