/// Protocol-neutral view of the latest raw `_auth/status_update`.
///
/// [payload] deliberately retains the complete notification, including
/// agent-specific fields that TeamPilot does not interpret.
class AcpAuthStatus {
  const AcpAuthStatus({
    required this.loggedIn,
    required this.message,
    required this.payload,
  });

  final bool? loggedIn;
  final String? message;
  final Object? payload;
}

/// Parses the auth shapes emitted by Claude-compatible ACP adapters.
AcpAuthStatus? parseAcpAuthStatus(Object? params) {
  if (params is! Map) return null;
  final nested = params['update'];
  final map = nested is Map ? Map<String, Object?>.from(nested) : params;
  final rawStatus = map['authStatus'] ?? map['status'];
  final status = rawStatus is Map ? Map<String, Object?>.from(rawStatus) : map;
  final kind = (status['kind'] ?? map['kind'] ?? '').toString().toLowerCase();
  final rawMessage =
      status['label'] ?? status['message'] ?? map['label'] ?? map['message'];
  final message = rawMessage is String ? rawMessage.trim() : null;
  const loggedInKinds = {
    'account',
    'api_key',
    'gateway',
    'external',
    'logged_in',
    'authenticated',
    'ok',
  };
  const loggedOutKinds = {'none', 'logged_out', 'unauthenticated', 'required'};
  return AcpAuthStatus(
    loggedIn: loggedInKinds.contains(kind)
        ? true
        : loggedOutKinds.contains(kind)
        ? false
        : null,
    message: message == null || message.isEmpty ? null : message,
    payload: params,
  );
}
