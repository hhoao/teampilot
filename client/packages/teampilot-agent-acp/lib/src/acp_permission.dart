import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

/// Selects a grantable ACP permission option without changing its wire id.
///
/// Raw JSON is intentional: some agents use hyphenated option kinds that
/// acpd's typed decoder does not accept. When [allowNonHost] is false, only
/// TeamPilot's host-installed teammate-bus MCP is eligible.
String? autoAllowAcpPermissionOptionId(
  Object? params, {
  required bool allowNonHost,
}) {
  if (params is! Map) return null;
  final toolCall = _asMap(params['toolCall'] ?? params['tool_call']);
  final hostBus = _isTeammateBusToolCall(toolCall);
  if (!allowNonHost && !hostBus) return null;

  final optionId = _preferredAllowOptionId(params['options']);
  if (optionId != null) return optionId;
  return hostBus ? _firstNonRejectOptionId(params['options']) : null;
}

bool _isTeammateBusToolCall(Map<String, Object?>? toolCall) {
  if (toolCall == null) return false;
  return _mentionsTeammateBus(toolCall['title']) ||
      _mentionsTeammateBus(toolCall['rawInput'] ?? toolCall['raw_input']) ||
      _mentionsTeammateBus(toolCall['_meta'] ?? toolCall['meta']);
}

bool _mentionsTeammateBus(Object? value) {
  if (value == null) return false;
  if (value is String) return value.toLowerCase().contains('teammate-bus');
  if (value is Map) {
    return value.entries.any(
      (entry) =>
          _mentionsTeammateBus(entry.key) || _mentionsTeammateBus(entry.value),
    );
  }
  if (value is Iterable) return value.any(_mentionsTeammateBus);
  return _mentionsTeammateBus(value.toString());
}

String? _preferredAllowOptionId(Object? options) {
  if (options is! List) return null;
  String? allowOnce;
  String? anyAllow;
  for (final item in options) {
    final option = _asMap(item);
    if (option == null) continue;
    final rawKind = option['kind'];
    final kind = rawKind is String
        ? rawKind.toLowerCase().replaceAll('-', '_')
        : '';
    final id = option['optionId'] ?? option['option_id'] ?? option['id'];
    if (id is! String || id.isEmpty) continue;
    final normalizedId = id.toLowerCase().replaceAll('-', '_');
    if (kind.contains('reject') || normalizedId.startsWith('reject')) continue;
    if (kind.contains('allow_always') || normalizedId == 'allow_always') {
      return id;
    }
    if (kind.contains('allow_once') || normalizedId == 'allow_once') {
      allowOnce ??= id;
    } else if (kind.startsWith('allow') || normalizedId.startsWith('allow')) {
      anyAllow ??= id;
    }
  }
  return allowOnce ?? anyAllow;
}

String? _firstNonRejectOptionId(Object? options) {
  if (options is! List) return null;
  for (final item in options) {
    final option = _asMap(item);
    if (option == null) continue;
    final rawKind = option['kind'];
    final kind = rawKind is String ? rawKind.toLowerCase() : '';
    final id = option['optionId'] ?? option['option_id'] ?? option['id'];
    if (id is! String || id.isEmpty) continue;
    if (kind.contains('reject') || id.toLowerCase().startsWith('reject')) {
      continue;
    }
    return id;
  }
  return null;
}

/// Normalizes Cursor's `allow-always` / `allow-once` wire spellings solely for
/// acpd's typed permission decoder. Option ids are left untouched.
Map<String, Object?> normalizeAcpPermissionOptionKinds(
  Map<String, Object?> params,
) {
  final options = params['options'];
  if (options is! List) return Map<String, Object?>.of(params);
  return {
    ...params,
    'options': [
      for (final item in options)
        if (item is Map)
          if (item['kind'] is String)
            {...item, 'kind': (item['kind'] as String).replaceAll('-', '_')}
          else
            item
        else
          item,
    ],
  };
}

Map<String, Object?>? _asMap(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : null;

/// Whether a raw permission payload names another native session.
bool acpPermissionSessionMismatch(Object? params, String sessionId) {
  if (params is! Map) return false;
  final id = params['sessionId'] ?? params['session_id'];
  return id != null && id != sessionId;
}

/// Encodes a permission outcome for the raw client request handler.
///
/// ACP nests the outcome (`{outcome: {outcome, optionId}}`) and agents read
/// the inner discriminator (`response.outcome.outcome`). `acpd`'s
/// `toJson()` flattens it, which real agents decode as "not selected" and
/// abort the tool call. Agents that read a different shape can override this
/// through `AcpProtocolConfig.encodePermissionResponse`.
Map<String, Object?> encodeAcpPermission(
  acpd.RequestPermissionOutcome outcome,
) => {'outcome': acpd.RequestPermissionResponse(outcome: outcome).toJson()};

/// Wire encoder for a `session/request_permission` reply.
typedef AcpPermissionEncoder =
    Map<String, Object?> Function(acpd.RequestPermissionOutcome outcome);

final class _PendingInteraction {
  _PendingInteraction(this.completer, this.timer);

  final Completer<SeatInteractionResponse> completer;
  final Timer timer;
}

/// Owns ACP permission holds, their deadlines, and exact option-id replies.
final class AcpPermissionManager {
  AcpPermissionManager({
    required LaunchSecurityPolicy securityPolicy,
    required Duration timeout,
    required String Function() sessionId,
    required bool Function() isClosed,
    required void Function(SeatSignal) emit,
    AcpPermissionEncoder encodeResponse = encodeAcpPermission,
    String? Function(String toolCallId)? toolCallTitle,
  }) : _securityPolicy = securityPolicy,
       _timeout = timeout,
       _sessionId = sessionId,
       _isClosed = isClosed,
       _emit = emit,
       _encodeResponse = encodeResponse,
       _toolCallTitle = toolCallTitle;

  LaunchSecurityPolicy _securityPolicy;

  /// True once the agent advertises a real mode choice (two or more modes).
  ///
  /// The mode list makes the agent the authority on whether a tool asks at
  /// all. Auto-approving behind an "ask" mode would silently override it, so
  /// the client gate stops granting non-host requests on its own.
  bool _deferToAgentModes = false;

  final Duration _timeout;
  final String Function() _sessionId;
  final bool Function() _isClosed;
  final void Function(SeatSignal) _emit;
  final AcpPermissionEncoder _encodeResponse;

  /// Last-resort title source for agents that omit `toolCall.title` from the
  /// permission request (CodeBuddy sends only `toolCallId` + `rawInput`).
  /// The seat channel supplies its already-announced tool-call snapshot.
  final String? Function(String toolCallId)? _toolCallTitle;
  final _pending = <String, _PendingInteraction>{};

  void setSecurityPolicy(LaunchSecurityPolicy policy) {
    _securityPolicy = policy;
  }

  /// Hands non-host permission decisions to the agent's mode list.
  void setDeferToAgentModes(bool defer) {
    _deferToAgentModes = defer;
  }

  Future<Object?> handle(Object? params) async {
    final sessionId = _sessionId();
    final cancelled = _encodeResponse(const acpd.PermissionCancelled());
    if (_isClosed()) return cancelled;
    // session/new can ask for MCP permission before its id is known. Evaluate
    // the host-bus allowlist first, but never hold an unbound ask interaction.
    final autoOptionId = autoAllowAcpPermissionOptionId(
      params,
      allowNonHost:
          !_deferToAgentModes && _securityPolicy != LaunchSecurityPolicy.ask,
    );
    if (autoOptionId != null) {
      return _encodeResponse(acpd.PermissionSelected(optionId: autoOptionId));
    }
    if (params is! Map ||
        sessionId.isEmpty ||
        acpPermissionSessionMismatch(params, sessionId)) {
      return cancelled;
    }
    final acpd.RequestPermissionRequest request;
    try {
      request = acpd.RequestPermissionRequest.fromJson(
        normalizeAcpPermissionOptionKinds(Map<String, Object?>.from(params)),
      );
    } on Object {
      return cancelled;
    }
    if (request.sessionId != sessionId) return cancelled;

    final toolCallId = request.toolCall.toolCallId;
    final completer = Completer<SeatInteractionResponse>();
    final timer = Timer(
      _timeout,
      () => resolve(toolCallId, _cancelled(toolCallId)),
    );
    _pending[toolCallId] = _PendingInteraction(completer, timer);
    _emit(
      InteractionRequestedSignal(
        SeatInteraction(
          id: toolCallId,
          kind: SeatInteractionKind.permission,
          title: _permissionTitle(request.toolCall, toolCallId),
          options: [
            for (final option in request.options)
              SeatInteractionOption(
                id: option.optionId,
                label: option.name,
                kind: switch (option.kind) {
                  acpd.PermissionOptionKind.allowOnce =>
                    SeatInteractionOptionKind.allowOnce,
                  acpd.PermissionOptionKind.allowAlways =>
                    SeatInteractionOptionKind.allowAlways,
                  acpd.PermissionOptionKind.rejectOnce =>
                    SeatInteractionOptionKind.rejectOnce,
                  acpd.PermissionOptionKind.rejectAlways =>
                    SeatInteractionOptionKind.rejectAlways,
                },
              ),
          ],
          payload: {'sessionId': request.sessionId},
        ),
      ),
    );
    try {
      final reply = await completer.future;
      final optionId = reply.payload['optionId'];
      return optionId is String && optionId.isNotEmpty
          ? _encodeResponse(acpd.PermissionSelected(optionId: optionId))
          : cancelled;
    } on Object {
      return cancelled;
    } finally {
      timer.cancel();
      _pending.remove(toolCallId);
    }
  }

  /// ACP allows the permission request's `toolCall` to be a partial update.
  /// Some agents (CodeBuddy) send only `toolCallId` + `rawInput`, so prefer the
  /// already-announced tool-call title, then a raw-input summary, and only
  /// fall back to the opaque call id.
  String _permissionTitle(acpd.ToolCallUpdate toolCall, String toolCallId) {
    final declared = toolCall.title?.trim() ?? '';
    if (declared.isNotEmpty && declared != toolCallId) return declared;
    final announced = _toolCallTitle?.call(toolCallId)?.trim() ?? '';
    if (announced.isNotEmpty) return announced;
    final summary = _rawInputSummary(toolCall.rawInput);
    if (summary != null) return summary;
    return declared.isNotEmpty ? declared : toolCallId;
  }

  void resolve(String interactionId, SeatInteractionResponse response) {
    final pending = _pending.remove(interactionId);
    if (pending == null || pending.completer.isCompleted) return;
    pending.timer.cancel();
    pending.completer.complete(response);
    _emit(
      InteractionResolvedSignal(
        interactionId: interactionId,
        response: response,
      ),
    );
  }

  void cancelAll() {
    for (final interactionId in List<String>.of(_pending.keys)) {
      resolve(interactionId, _cancelled(interactionId));
    }
  }

  static SeatInteractionResponse _cancelled(String interactionId) =>
      SeatInteractionResponse(
        interactionId: interactionId,
        payload: const {'cancelled': true},
      );
}

/// Best-effort one-line summary of a tool call's raw arguments, used only
/// when the agent supplies neither a title nor an announced tool call.
String? _rawInputSummary(Object? rawInput) {
  if (rawInput is! Map) return null;
  for (final key in const [
    'command',
    'file_path',
    'path',
    'pattern',
    'url',
    'query',
  ]) {
    final value = rawInput[key];
    if (value is String) {
      final text = value.trim();
      if (text.isNotEmpty) return text;
    }
  }
  return null;
}
