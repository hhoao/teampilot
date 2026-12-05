import 'dart:async';
import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../repositories/ssh_credential_store.dart';
import '../../utils/logging/logger_utils.dart';
import '../vault/vault_access.dart';
import 'phone_relay_tunnel.dart';
import 'ssh_device_key.dart';

typedef RelayTunnelFactory = PhoneRelayTunnel Function();

/// Keeps one live relay tunnel per paired profile on the phone.
///
/// While an entry exists, every dial for that profile routes through the
/// registry (see `SshClientFactory.dialTargetResolver`), so pooled storage
/// clients and member sessions ride the same loopback port until the profile
/// disconnects. The loopback address is never persisted.
class PairedRelayTunnelRegistry {
  PairedRelayTunnelRegistry({
    required this.credentialStore,
    this.tunnelFactory,
    this.vault,
  });

  final SshCredentialStore credentialStore;
  final RelayTunnelFactory? tunnelFactory;
  final VaultAccess? vault;

  final _tunnels = <String, PhoneRelayTunnel>{};
  final _deviceIds = <String, String>{};

  /// Opens (or reuses) the SSH tunnel for [profile].
  Future<({InternetAddress address, int port})> ensureSshTunnel(
    SshProfile profile,
  ) async {
    final existing = _tunnels[profile.id];
    if (existing != null && !existing.isClosed) {
      return (address: existing.address, port: existing.port);
    }
    final hostId = profile.pairedDesktopId;
    final relayUrl = profile.relayUrl;
    if (hostId == null ||
        hostId.isEmpty ||
        relayUrl == null ||
        relayUrl.isEmpty) {
      throw const SocketException('profile has no relay endpoint');
    }

    final grant = await relayGrantFor(profile);
    if (grant == null || grant.isEmpty) {
      throw const SocketException('no relay grant stored for profile');
    }

    final tunnel = _tunnels[profile.id] =
        (tunnelFactory ?? PhoneRelayTunnel.new)();
    try {
      await tunnel.open(
        relayUrl: Uri.parse(relayUrl),
        hostId: hostId,
        channel: 'ssh',
        deviceId: await _deviceIdFor(profile.id),
        relayGrant: grant,
      );
    } on Object catch (error, stackTrace) {
      AppLogger.instance.w(
        '[connect-relay] ssh tunnel failed class=${error.runtimeType}',
        stackTrace: stackTrace,
      );
      await tunnel.close();
      _tunnels.remove(profile.id);
      rethrow;
    }
    return (address: tunnel.address, port: tunnel.port);
  }

  /// Opens (or reuses) a tunnel that reaches [workload] through [home].
  ///
  /// The tunnel runs over the home's relay pairing (host id, grant) but asks
  /// the home to dial the workload host's own address (the `target`), so a
  /// device that cannot reach the workload host directly can still connect to
  /// it via the home. Keyed by the workload's id so the existing [targetFor]
  /// routes that workload's dials through the loopback.
  Future<({InternetAddress address, int port})> ensureHomeRoutedTunnel({
    required SshProfile workload,
    required SshProfile home,
  }) async {
    final existing = _tunnels[workload.id];
    if (existing != null && !existing.isClosed) {
      return (address: existing.address, port: existing.port);
    }
    final hostId = home.pairedDesktopId;
    final relayUrl = home.relayUrl;
    if (hostId == null ||
        hostId.isEmpty ||
        relayUrl == null ||
        relayUrl.isEmpty) {
      throw const SocketException('home profile has no relay endpoint');
    }
    final grant = await relayGrantFor(home);
    if (grant == null || grant.isEmpty) {
      throw const SocketException('no relay grant stored for home profile');
    }

    final target = '${workload.host}:${workload.port}';
    final tunnel = _tunnels[workload.id] =
        (tunnelFactory ?? PhoneRelayTunnel.new)();
    try {
      await tunnel.open(
        relayUrl: Uri.parse(relayUrl),
        hostId: hostId,
        channel: 'ssh',
        deviceId: await _deviceIdFor(home.id),
        relayGrant: grant,
        target: target,
      );
    } on Object catch (error, stackTrace) {
      AppLogger.instance.w(
        '[connect-relay] home-routed ssh tunnel failed '
        'class=${error.runtimeType}',
        stackTrace: stackTrace,
      );
      await tunnel.close();
      _tunnels.remove(workload.id);
      rethrow;
    }
    return (address: tunnel.address, port: tunnel.port);
  }

  /// Vault entry first (vault-first credentials), then the keychain.
  Future<String?> relayGrantFor(SshProfile profile) async {
    final entryId = profile.vaultEntryId?.trim() ?? '';
    if (vault != null && entryId.isNotEmpty) {
      try {
        final grant = await vault!.functionalField(entryId, 'relayGrant');
        if (grant != null && grant.isNotEmpty) return grant;
      } on Object catch (error) {
        // Read failures (locked, corrupt) fall through to the keychain; log
        // only the type so a locked vault is distinguishable from a missing
        // grant without ever touching the value.
        AppLogger.instance.w(
          '[connect-relay] vault grant read failed: ${error.runtimeType}',
        );
      }
    }
    return credentialStore.loadRelayGrant(profile.id);
  }

  Future<void> closeFor(String profileId) async {
    final tunnel = _tunnels.remove(profileId);
    await tunnel?.close();
  }

  /// Loopback target while a tunnel lives; null means dial directly.
  Future<({InternetAddress address, int port})?> targetFor(
    String profileId,
  ) async {
    final tunnel = _tunnels[profileId];
    if (tunnel == null || tunnel.isClosed) return null;
    return (address: tunnel.address, port: tunnel.port);
  }

  Future<String> _deviceIdFor(String profileId) async {
    final cached = _deviceIds[profileId];
    if (cached != null) return cached;
    final pem = await credentialStore.loadDevicePrivateKey();
    if (pem == null || pem.trim().isEmpty) {
      throw const SocketException('device key missing');
    }
    final deviceId = SshDeviceKey.deviceIdFromPem(pem);
    return _deviceIds[profileId] = deviceId;
  }

  Future<void> dispose() async {
    final tunnels = List.of(_tunnels.values);
    _tunnels.clear();
    for (final tunnel in tunnels) {
      await tunnel.close();
    }
  }
}

/// Probes whether this device can open a TCP connection to `host:port` directly.
typedef SshHostReachability = Future<bool> Function(String host, int port);

/// Resolves the dial target for [profile], or null to dial `profile.host`
/// directly.
///
/// Order:
///  1. a live tunnel for the profile wins (home-routed or paired), so pooled
///     and repeat dials ride the same loopback;
///  2. a paired profile, or the home itself, is left alone — it manages its own
///     transport;
///  3. a workload host that this device can reach directly dials directly;
///  4. a workload host it cannot reach is reached through [home] (the home
///     dials the workload address on this device's behalf).
///
/// Any home-route failure returns null so the caller keeps the original direct
/// attempt — the feature degrades to the pre-existing behaviour, never a new
/// failure.
Future<({InternetAddress address, int port})?> resolveWorkloadDialTarget({
  required SshProfile profile,
  required PairedRelayTunnelRegistry tunnels,
  required SshProfile? home,
  required SshHostReachability reachable,
  Future<({InternetAddress address, int port})?> Function(SshProfile workload)?
      viaHomeJump,
}) async {
  // Direct first: a reachable endpoint always wins, even when a relay tunnel is
  // already open. Riding the relay costs an extra hop and its bandwidth, so a
  // device on the same network must not take it. The caller caches the probe,
  // so the unreachable case pays at most one probe per TTL.
  if (await reachable(profile.host, profile.port)) return null;
  final existing = await tunnels.targetFor(profile.id);
  if (existing != null) return existing;
  if (profile.pairedDesktopId != null) return null;
  if (home == null || home.id == profile.id) return null;
  // Unreachable directly: reach through the home. A relay-paired home tunnels
  // over the relay; a direct-SSH home needs an SSH jump (forwardLocal). When the
  // relay-paired home itself is directly reachable, the jump is the shorter
  // path: device -> home -> workload instead of device -> relay -> home.
  final relayPaired =
      home.pairedDesktopId != null && (home.relayUrl ?? '').isNotEmpty;
  if (relayPaired) {
    final homeReachable = await reachable(home.host, home.port);
    if (homeReachable && viaHomeJump != null) {
      try {
        return await viaHomeJump(profile);
      } on Object {
        // Fall back to the relay path below.
      }
    }
    try {
      return await tunnels.ensureHomeRoutedTunnel(workload: profile, home: home);
    } on Object {
      // Fall through to the SSH-jump path below.
    }
  }
  if (viaHomeJump != null) {
    try {
      return await viaHomeJump(profile);
    } on Object {
      return null;
    }
  }
  return null;
}
