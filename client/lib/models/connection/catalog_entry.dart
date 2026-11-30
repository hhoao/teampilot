import 'package:flutter/foundation.dart';

import '../ssh_auth_type.dart';
import 'machine_id.dart';

/// What the home plane knows about a machine.
///
/// Membership ([machineId], [displayName]) is always present. The plane may also
/// carry the home's canonical dial address ([host], [port], [username],
/// [authType]) so a machine created on the home is reachable from every paired
/// device without re-entering it. The credential itself is never stored here
/// (it lives in the vault).
///
/// The address is optional: a membership-only entry (an older plane file, or a
/// machine whose address has not been backfilled yet) still parses, and
/// [hasAddress] reports whether this entry can describe a dial target at all.
@immutable
final class SshCatalogEntry {
  const SshCatalogEntry({
    required this.machineId,
    required this.displayName,
    this.updatedAt = 0,
    this.host,
    this.port,
    this.username,
    this.authType,
  });

  factory SshCatalogEntry.fromJson(Map<String, Object?> json) => SshCatalogEntry(
    machineId: MachineId(json['machineId'] as String? ?? ''),
    displayName: json['displayName'] as String? ?? '',
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    host: json['host'] as String?,
    port: (json['port'] as num?)?.toInt(),
    username: json['username'] as String?,
    authType: _authTypeFromJson(json['authType'] as String?),
  );

  final MachineId machineId;
  final String displayName;
  final int updatedAt;

  /// The home's canonical address for this machine, if known.
  final String? host;
  final int? port;
  final String? username;
  final SshAuthType? authType;

  bool get hasAddress => (host ?? '').trim().isNotEmpty;

  Map<String, Object?> toJson() => {
    'machineId': machineId.value,
    'displayName': displayName,
    'updatedAt': updatedAt,
    if (host != null) 'host': host,
    if (port != null) 'port': port,
    if (username != null) 'username': username,
    if (authType != null) 'authType': authType!.name,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SshCatalogEntry &&
          machineId == other.machineId &&
          displayName == other.displayName &&
          updatedAt == other.updatedAt &&
          host == other.host &&
          port == other.port &&
          username == other.username &&
          authType == other.authType;

  @override
  int get hashCode =>
      Object.hash(machineId, displayName, updatedAt, host, port, username, authType);
}

SshAuthType? _authTypeFromJson(String? value) {
  if (value == null) return null;
  for (final type in SshAuthType.values) {
    if (type.name == value) return type;
  }
  return null;
}
