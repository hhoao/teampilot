import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';

import 'agent_identity.dart';
import 'acp_session_selection.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

@immutable
class SessionMemberBinding {
  const SessionMemberBinding({
    required this.rosterMemberId,
    required this.taskId,
    String? typeId,
    this.cli,
    this.nativeSessionIds = const {},
    this.protocol = AgentProtocol.tui,
    LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
    String acpMode = '',
    Map<String, String> acpConfig = const {},
  }) : typeId = typeId ?? rosterMemberId,
       acpPermission = protocol == AgentProtocol.acp
           ? acpPermission
           : LaunchSecurityPolicy.fullAccess,
       acpMode = protocol == AgentProtocol.acp ? acpMode : '',
       acpConfig = protocol == AgentProtocol.acp
           ? acpConfig
           : const <String, String>{};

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
      protocol:
          _protocolOrNull(json['protocol']) ??
          _legacyAcpProtocol(json['acp']) ??
          AgentProtocol.tui,
      acpPermission: acpPermissionFromJson(json['acpPermission']),
      acpMode: json['acpMode'] as String? ?? '',
      acpConfig: _stringMap(json['acpConfig']),
    );
  }

  /// The runtime instance id (pod). Named `rosterMemberId` for history.
  final String rosterMemberId;

  /// The member **type** this instance belongs to (the routing key).
  final String typeId;
  final String taskId;

  /// Session-pinned CLI for this member. Null on legacy bindings.
  final AgentId? cli;

  /// CLI-native resume ids keyed by [AgentId.value]. Empty for `clientPinned`
  /// CLIs (claude/flashskyai), where the native id equals [taskId]. Holds the
  /// pre-allocated cursor chat id and captured codex/opencode session ids. See
  /// `docs/session-resume-architecture.md`.
  final Map<String, String> nativeSessionIds;

  /// Launch protocol for this mixed seat (`tui` or `acp`).
  final AgentProtocol protocol;

  bool get isAcp => protocol == AgentProtocol.acp;

  /// Durable ACP compose permission for this mixed seat. Forced to
  /// [LaunchSecurityPolicy.fullAccess] when [isAcp] is false.
  final LaunchSecurityPolicy acpPermission;

  /// Durable ACP session mode for this seat, or '' for the agent default.
  final String acpMode;

  /// Durable ACP config options for this seat, by option id.
  final Map<String, String> acpConfig;

  /// Returns this binding with the seat's live ACP selection recorded, or
  /// `this` unchanged when it already matches.
  SessionMemberBinding withAcpSelection(AcpSessionSelection selection) {
    final mode = isAcp ? selection.mode.trim() : '';
    final config = isAcp ? selection.config : const <String, String>{};
    if (acpMode == mode && mapEquals(acpConfig, config)) return this;
    return SessionMemberBinding(
      rosterMemberId: rosterMemberId,
      taskId: taskId,
      typeId: typeId,
      cli: cli,
      nativeSessionIds: nativeSessionIds,
      protocol: protocol,
      acpPermission: acpPermission,
      acpMode: mode,
      acpConfig: config,
    );
  }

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
      protocol: protocol,
      acpPermission: acpPermission,
      acpMode: acpMode,
      acpConfig: acpConfig,
    );
  }

  Map<String, Object?> toJson() => {
    'rosterMemberId': rosterMemberId,
    if (typeId != rosterMemberId) 'typeId': typeId,
    'taskId': taskId,
    if (cli != null) 'cli': cli!.value,
    if (nativeSessionIds.isNotEmpty) 'nativeSessionIds': nativeSessionIds,
    // Always persisted, so a seat's mode never depends on a missing key being
    // interpreted by a future default.
    'protocol': protocol.name,
    if (isAcp)
      if (acpPermissionToJson(acpPermission) case final id?)
        'acpPermission': id,
    if (isAcp && acpMode.isNotEmpty) 'acpMode': acpMode,
    if (isAcp && acpConfig.isNotEmpty) 'acpConfig': acpConfig,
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
            protocol == other.protocol &&
            acpPermission == other.acpPermission &&
            acpMode == other.acpMode &&
            mapEquals(acpConfig, other.acpConfig);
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
    protocol,
    acpPermission,
    acpMode,
    Object.hashAll(acpConfig.entries.map((e) => Object.hash(e.key, e.value))),
  );
}

Map<String, String> _stringMap(Object? raw) {
  if (raw is! Map) return const {};
  return {
    for (final entry in raw.entries)
      if (entry.value != null && '${entry.key}'.trim().isNotEmpty)
        '${entry.key}'.trim(): '${entry.value}',
  };
}

AgentProtocol? _protocolOrNull(Object? value) => switch (value) {
  'acp' => AgentProtocol.acp,
  'tui' => AgentProtocol.tui,
  _ => null,
};

/// Legacy bindings predating the `protocol` key stored a boolean `acp` flag.
AgentProtocol? _legacyAcpProtocol(Object? value) => switch (value) {
  true => AgentProtocol.acp,
  false => AgentProtocol.tui,
  _ => null,
};
