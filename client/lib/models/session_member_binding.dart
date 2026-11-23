import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';

import 'agent_identity.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

@immutable
class SessionMemberBinding {
  const SessionMemberBinding({
    required this.rosterMemberId,
    required this.taskId,
    String? typeId,
    this.cli,
    this.nativeSessionIds = const {},
    this.acp = false,
    LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
  }) : typeId = typeId ?? rosterMemberId,
       acpPermission = acp ? acpPermission : LaunchSecurityPolicy.fullAccess;

  factory SessionMemberBinding.fromJson(Map<String, Object?> json) {
    final instanceId = json['rosterMemberId'] as String? ?? '';
    final nativeRaw = json['nativeSessionIds'];
    final native = nativeRaw is Map
        ? {
            for (final e in nativeRaw.entries)
              if (e.value != null) '${e.key}': '${e.value}',
          }
        : const <String, String>{};
    return SessionMemberBinding(
      rosterMemberId: instanceId,
      taskId: json['taskId'] as String? ?? '',
      typeId: json['typeId'] as String? ?? instanceId,
      cli: tryDecodeAgentId(json['cli']),
      nativeSessionIds: native,
      acp: json['acp'] == true,
      acpPermission: acpPermissionFromJson(json['acpPermission']),
    );
  }

  /// The runtime instance id (pod). Named `rosterMemberId` for history.
  final String rosterMemberId;

  /// The member **type** this instance belongs to (the routing key).
  final String typeId;
  final String taskId;

  /// Session-pinned CLI for this member. Null on legacy bindings.
  final AgentId? cli;

  /// CLI-native resume ids keyed by [AgentIdentityRef.value]. Empty for `clientPinned`
  /// CLIs (claude/flashskyai), where the native id equals [taskId]. Holds the
  /// pre-allocated cursor chat id and captured codex/opencode session ids. See
  /// `docs/session-resume-architecture.md`.
  final Map<String, String> nativeSessionIds;

  final bool acp;

  /// Durable ACP compose permission for this mixed seat. Forced to
  /// [LaunchSecurityPolicy.fullAccess] when [acp] is false.
  final LaunchSecurityPolicy acpPermission;

  /// Returns this binding with [nativeId] recorded for [toolValue], or `this`
  /// unchanged when already equal.
  SessionMemberBinding withNativeSessionId(String toolValue, String nativeId) {
    final tool = toolValue.trim();
    final id = nativeId.trim();
    if (tool.isEmpty || id.isEmpty || nativeSessionIds[tool] == id) return this;
    return SessionMemberBinding(
      rosterMemberId: rosterMemberId,
      taskId: taskId,
      typeId: typeId,
      cli: cli,
      nativeSessionIds: {...nativeSessionIds, tool: id},
      acp: acp,
      acpPermission: acpPermission,
    );
  }

  Map<String, Object?> toJson() => {
    'rosterMemberId': rosterMemberId,
    if (typeId != rosterMemberId) 'typeId': typeId,
    'taskId': taskId,
    if (cli != null) 'cli': cli!.value,
    if (nativeSessionIds.isNotEmpty) 'nativeSessionIds': nativeSessionIds,
    // Always persisted (true or false), so a seat's mode never depends on a
    // missing key being interpreted by a future default.
    'acp': acp,
    if (acp)
      if (acpPermissionToJson(acpPermission) case final id?)
        'acpPermission': id,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SessionMemberBinding &&
            runtimeType == other.runtimeType &&
            rosterMemberId == other.rosterMemberId &&
            typeId == other.typeId &&
            taskId == other.taskId &&
            cli == other.cli &&
            mapEquals(nativeSessionIds, other.nativeSessionIds) &&
            acp == other.acp &&
            acpPermission == other.acpPermission;
  }

  @override
  int get hashCode => Object.hash(
    rosterMemberId,
    typeId,
    taskId,
    cli,
    Object.hashAll(
      nativeSessionIds.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    acp,
    acpPermission,
  );
}
