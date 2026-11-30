/// Shared wire keys and paths for the self-hosted TeamPilot Connect relay
/// (`tools/teampilot_connect_relay`).
///
/// The tool reimplements these constants on purpose: it must never grow a
/// path dependency back into the TeamPilot client tree. Keep both sides in
/// sync when changing the protocol.
abstract final class ConnectRelayProtocol {
  static const healthPath = '/health';
  static const registerPath = '/register';
  static const dialPath = '/dial';
  static const splicePath = '/splice';

  /// Dial notification `{type: "dial", ...}` sent to the registered desktop.
  static const typeDial = 'dial';

  static const keyType = 'type';
  static const keyChannel = 'channel';
  static const keySpliceId = 'spliceId';
  static const keyDeviceId = 'deviceId';
  static const keyInviteToken = 'inviteToken';
  static const keyRelayGrant = 'relayGrant';

  /// Optional `host:port` the paired desktop should dial instead of its own
  /// sshd. Only meaningful on the `ssh` channel; the desktop validates it.
  static const keyTarget = 'target';

  /// Query keys for the /dial WebSocket upgrade.
  static const queryHostId = 'hostId';

  /// Pairing channel: forwards bytes to the local pairing HTTPS listener.
  static const channelPair = 'pair';

  /// SSH channel: forwards bytes to the local sshd listener.
  static const channelSsh = 'ssh';

  static Map<String, Object?> dialNotification({
    required String channel,
    required String spliceId,
    String? deviceId,
    String? inviteToken,
    String? relayGrant,
  }) => {
    keyType: typeDial,
    keyChannel: channel,
    keySpliceId: spliceId,
    if (deviceId != null && deviceId.isNotEmpty) keyDeviceId: deviceId,
    if (inviteToken != null && inviteToken.isNotEmpty)
      keyInviteToken: inviteToken,
    if (relayGrant != null && relayGrant.isNotEmpty) keyRelayGrant: relayGrant,
  };

  /// Parses an opaque `host:port` target (IPv4/hostname + numeric port).
  /// Returns null for anything malformed so a bad target never reaches dialing.
  static ({String host, int port})? parseTarget(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return null;
    final colon = value.lastIndexOf(':');
    if (colon <= 0 || colon >= value.length - 1) return null;
    final host = value.substring(0, colon).trim();
    final port = int.tryParse(value.substring(colon + 1).trim());
    if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
    return (host: host, port: port);
  }
}
