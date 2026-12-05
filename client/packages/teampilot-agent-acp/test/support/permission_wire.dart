import 'package:acpd/acpd.dart' as acpd;

/// Sends a raw `session/request_permission` and decodes the ACP wire shape.
///
/// Deliberately avoids `acpd.AgentContext.requestPermission`: its flat parser
/// accepts the invalid `{outcome, optionId}` reply, which is exactly how a
/// missing nesting regression goes unnoticed. Real agents read
/// `response.outcome.outcome` and decode the flat form as "not selected".
Future<acpd.RequestPermissionOutcome> requestPermissionOverWire(
  acpd.Connection connection,
  acpd.RequestPermissionRequest request, {
  Duration timeout = const Duration(seconds: 2),
}) => connection.sendRequest(
  acpd.RequestPermissionRequest.methodName,
  params: request.toJson(),
  mapResult: decodePermissionReply,
  timeout: timeout,
);

/// Decodes an ACP-nested `session/request_permission` reply.
acpd.RequestPermissionOutcome decodePermissionReply(Object? raw) {
  final envelope = raw is Map
      ? Map<String, Object?>.from(raw)
      : const <String, Object?>{};
  final inner = envelope['outcome'];
  if (inner is! Map) {
    throw FormatException('permission reply must nest the outcome: $envelope');
  }
  return acpd.RequestPermissionOutcome.fromJson(
    Map<String, Object?>.from(inner),
  );
}
