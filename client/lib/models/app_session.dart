export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show isValidTeamGenerationWorkflowId, requireValidTeamGenerationWorkflowId;

import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';

import 'member_instance.dart';
import 'acp_session_selection.dart';
import 'session_continue_overrides.dart';
import 'session_member_binding.dart';
import 'simple_launch_identity.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'workspace_folder.dart';
import 'workspace_topology.dart';

/// Runtime pods for [session.members], resolved from [team] member **types**.
///
/// Trusts session bindings as the pod list (createSession may have healed
/// expansion from workspace pins). Does **not** re-expand from
/// [TeamMemberConfig.replicas], which can lag behind disk after placement
/// saves — filtering an expand of stale replicas=1 drops `builder-0`/`builder-1`.
///
/// Lives here (not [member_instance.dart]) to avoid an AppSession import cycle
/// through [workspace_topology].
List<TeamMemberConfig> sessionRosterMembers(
  AppSession session,
  TeamProfile team,
) {
  final typesById = {for (final m in team.members) m.id: m};
  final poolSizeByType = <String, int>{};
  for (final b in session.members) {
    final type = _sessionBindingMemberType(b, typesById);
    if (type == null) continue;
    poolSizeByType[type.id] = (poolSizeByType[type.id] ?? 0) + 1;
  }

  final out = <TeamMemberConfig>[];
  for (final b in session.members) {
    final type = _sessionBindingMemberType(b, typesById);
    if (type == null) continue;
    final instanceId = b.rosterMemberId.trim();
    if (instanceId.isEmpty) continue;
    final pool = poolSizeByType[type.id] ?? 1;
    final ordinal = _sessionBindingOrdinal(instanceId, type.id);
    // Numbered ids need replicas > 1 so [MemberInstance] keeps `type-N` naming.
    final replicas = instanceId == type.id && pool <= 1
        ? 1
        : (pool > ordinal ? pool : ordinal + 1).clamp(2, 999);
    out.add(
      MemberInstance(
        type: type,
        ordinal: ordinal,
        replicas: replicas,
      ).toMemberConfig(),
    );
  }
  return out;
}

/// Pod list for Claude / native CLI roster writers (`config.json`, inboxes).
///
/// Same members as [sessionRosterMembers] today. Call sites that stage CLI
/// team files must use this (or [runtimeRosterMembers] without a session),
/// never raw [TeamProfile.members].
List<TeamMemberConfig> cliTeamRosterMembers(
  AppSession session,
  TeamProfile team,
) => sessionRosterMembers(session, team);

TeamMemberConfig? _sessionBindingMemberType(
  SessionMemberBinding binding,
  Map<String, TeamMemberConfig> typesById,
) {
  final typeId = binding.typeId.trim();
  final direct = typesById[typeId];
  if (direct != null) return direct;
  final instanceId = binding.rosterMemberId.trim();
  final byInstance = typesById[instanceId];
  if (byInstance != null) return byInstance;
  final dash = instanceId.lastIndexOf('-');
  if (dash <= 0) return null;
  final suffix = instanceId.substring(dash + 1);
  if (int.tryParse(suffix) == null) return null;
  return typesById[instanceId.substring(0, dash)];
}

int _sessionBindingOrdinal(String instanceId, String typeId) {
  if (instanceId == typeId) return 0;
  final prefix = '$typeId-';
  if (!instanceId.startsWith(prefix)) return 0;
  return int.tryParse(instanceId.substring(prefix.length)) ?? 0;
}

enum AppSessionLaunchState { created, started }

/// Durable session role. Persisted as a string; unknown values fail closed
/// to [normal] so old/future writers never gain generation privileges.
enum SessionPurpose {
  normal('normal'),
  teamGeneration('teamGeneration');

  const SessionPurpose(this.value);
  final String value;

  static SessionPurpose decode(Object? raw) {
    final value = raw?.toString().trim() ?? '';
    return SessionPurpose.values.firstWhere(
      (purpose) => purpose.value == value,
      orElse: () => SessionPurpose.normal,
    );
  }
}

@immutable
class AppSession {
  const AppSession._({
    required this.sessionId,
    required this.workspaceId,
    required this.folders,
    this.memberTargets = const {},
    this.display = '',
    this.sessionTeam = '',
    this.profileId = '',
    this.cliTeamName = '',
    this.cli,
    this.provider = '',
    this.model = '',
    this.effort = '',
    this.acpMode = '',
    this.acpConfig = const {},
    this.presetId = '',
    this.members = const [],
    this.nativeSessionIds = const {},
    this.launchState = AppSessionLaunchState.created,
    required this.createdAt,
    this.updatedAt = 0,
    this.pinned = false,
    this.sortOrder = 0,
    this.expertKey = '',
    this.continueOverrides = const SessionContinueOverrides(),
    this.archived = false,
    this.purpose = SessionPurpose.normal,
    String workflowId = '',
    this.protocol = AgentProtocol.tui,
    this.acpPermission = LaunchSecurityPolicy.fullAccess,
  }) : workflowId = purpose == SessionPurpose.teamGeneration ? workflowId : '';

  factory AppSession({
    required String sessionId,
    required String workspaceId,
    List<WorkspaceFolder> folders = const [],
    Map<String, String> memberTargets = const {},
    String display = '',
    String sessionTeam = '',
    String profileId = '',
    String cliTeamName = '',
    AgentId? cli,
    String provider = '',
    String model = '',
    String effort = '',
    String acpMode = '',
    Map<String, String> acpConfig = const {},
    String presetId = '',
    List<SessionMemberBinding> members = const [],
    Map<String, String> nativeSessionIds = const {},
    AppSessionLaunchState launchState = AppSessionLaunchState.created,
    required int createdAt,
    int updatedAt = 0,
    bool pinned = false,
    int sortOrder = 0,
    String expertKey = '',
    SessionContinueOverrides continueOverrides =
        const SessionContinueOverrides(),
    bool archived = false,
    SessionPurpose purpose = SessionPurpose.normal,
    String workflowId = '',
    AgentProtocol? protocol,
    LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
  }) {
    final resolvedProtocol = protocol ?? AgentProtocol.tui;
    return AppSession._(
      sessionId: sessionId,
      workspaceId: workspaceId,
      folders: List.unmodifiable(folders),
      memberTargets: Map.unmodifiable({
        for (final e in memberTargets.entries)
          if (e.key.trim().isNotEmpty && e.value.trim().isNotEmpty)
            e.key.trim(): e.value.trim(),
      }),
      display: display,
      sessionTeam: sessionTeam,
      profileId: profileId,
      cliTeamName: cliTeamName,
      cli: cli,
      provider: provider.trim(),
      model: model.trim(),
      effort: effort.trim(),
      acpMode: resolvedProtocol == AgentProtocol.acp ? acpMode.trim() : '',
      acpConfig: resolvedProtocol == AgentProtocol.acp
          ? Map.unmodifiable(acpConfig)
          : const {},
      presetId: presetId.trim(),
      members: members,
      nativeSessionIds: nativeSessionIds,
      launchState: launchState,
      createdAt: createdAt,
      updatedAt: updatedAt,
      pinned: pinned,
      sortOrder: sortOrder,
      expertKey: expertKey.trim(),
      continueOverrides: continueOverrides,
      archived: archived,
      purpose: purpose,
      workflowId: workflowId,
      protocol: resolvedProtocol,
      acpPermission: resolvedProtocol == AgentProtocol.acp
          ? acpPermission
          : LaunchSecurityPolicy.fullAccess,
    );
  }

  factory AppSession.fromJson(Map<String, Object?> json) {
    final launchRaw = json['launchState'] as String? ?? 'created';
    final launch = AppSessionLaunchState.values.firstWhere(
      (e) => e.name == launchRaw,
      orElse: () => AppSessionLaunchState.created,
    );
    final membersRaw = json['members'];
    final members = membersRaw is List
        ? membersRaw
              .whereType<Map>()
              .map(
                (e) =>
                    SessionMemberBinding.fromJson(Map<String, Object?>.from(e)),
              )
              .toList()
        : const <SessionMemberBinding>[];
    final nativeRaw = json['nativeSessionIds'];
    final native = nativeRaw is Map
        ? {
            for (final e in nativeRaw.entries)
              if (e.value != null) '${e.key}': '${e.value}',
          }
        : const <String, String>{};
    final targetsRaw = json['memberTargets'];
    final targets = targetsRaw is Map
        ? <String, String>{
            for (final e in targetsRaw.entries)
              if ('${e.key}'.trim().isNotEmpty &&
                  '${e.value}'.trim().isNotEmpty)
                '${e.key}'.trim(): '${e.value}'.trim(),
          }
        : const <String, String>{};
    return AppSession(
      sessionId: json['sessionId'] as String? ?? '',
      workspaceId: json['workspaceId'] as String? ?? '',
      folders: foldersFromJson(json['folders']),
      memberTargets: targets,
      display: json['display'] as String? ?? '',
      sessionTeam: json['sessionTeam'] as String? ?? '',
      profileId: json['profileId'] as String? ?? '',
      cliTeamName: json['cliTeamName'] as String? ?? '',
      cli: tryDecodeAgentId(json['cli']),
      provider: json['provider'] as String? ?? '',
      model: json['model'] as String? ?? '',
      effort: json['effort'] as String? ?? '',
      acpMode: json['acpMode'] as String? ?? '',
      acpConfig: _stringMap(json['acpConfig']),
      presetId: json['presetId'] as String? ?? '',
      members: members,
      nativeSessionIds: native,
      launchState: launch,
      createdAt: json['createdAt'] as int? ?? 0,
      updatedAt: json['updatedAt'] as int? ?? 0,
      pinned: json['pinned'] as bool? ?? false,
      sortOrder: json['sortOrder'] as int? ?? 0,
      expertKey: json['expertKey'] as String? ?? '',
      continueOverrides: SessionContinueOverrides.fromJson(
        json['continueOverrides'] is Map
            ? Map<String, Object?>.from(json['continueOverrides'] as Map)
            : null,
      ),
      archived: json['archived'] as bool? ?? false,
      purpose: SessionPurpose.decode(json['purpose']),
      workflowId: json['workflowId'] as String? ?? '',
      protocol:
          _protocolOrNull(json['protocol']) ??
          _legacyAcpProtocol(json['acp']),
      acpPermission: acpPermissionFromJson(json['acpPermission']),
    );
  }

  final String sessionId;
  final String workspaceId;
  final List<WorkspaceFolder> folders;

  /// Mixed workspace: runtime instance id → machine target id.
  final Map<String, String> memberTargets;

  final String display;

  String get firstFolderPath => folders.isEmpty ? '' : folders.first.path;
  List<String> get extraFolderPaths => folders.length <= 1
      ? const []
      : folders.skip(1).map((f) => f.path).toList(growable: false);
  List<String> get folderPaths =>
      folders.map((f) => f.path).toList(growable: false);

  /// Working directory + add-dirs for [memberId] against [folders].
  ({String workingDirectory, List<String> addDirs}) workDirsForMember(
    String? memberId, {
    required List<WorkspaceFolder> folders,
    required bool usesPosixPaths,
  }) {
    if (memberId == null || memberId.trim().isEmpty) {
      return personalWorkDirsForPrimaryPath(
        folders,
        firstFolderPath,
        usesPosixPaths: usesPosixPaths,
      );
    }
    final targetId = memberTargetForInstanceId(memberTargets, memberId);
    if (targetId == null) {
      return (workingDirectory: firstFolderPath, addDirs: extraFolderPaths);
    }
    final work = memberWorkDirsForTarget(folders, targetId);
    if (work.workingDirectory.isEmpty) {
      return (workingDirectory: firstFolderPath, addDirs: extraFolderPaths);
    }
    return work;
  }

  final String sessionTeam;
  final String profileId;
  final String cliTeamName;
  final AgentId? cli;

  /// Simple launch: denormalized provider/model/effort (see [simpleIdentity]).
  final String provider;
  final String model;
  final String effort;

  /// Durable ACP session mode. Seeded by the landing pick, then rewritten
  /// whenever the operator switches mode inside the session, so every attach
  /// restores it instead of the agent's own default.
  final String acpMode;

  /// Durable ACP config options by option id, same lifecycle as [acpMode].
  final Map<String, String> acpConfig;

  /// Simple launch: provenance of the global CLI preset chosen at create.
  final String presetId;

  final List<SessionMemberBinding> members;
  final Map<String, String> nativeSessionIds;

  AppSession withNativeSessionId(String toolValue, String nativeId) {
    final tool = toolValue.trim();
    final id = nativeId.trim();
    if (tool.isEmpty || id.isEmpty || nativeSessionIds[tool] == id) return this;
    return copyWith(nativeSessionIds: {...nativeSessionIds, tool: id});
  }

  /// Records the live ACP selection for the personal seat (null [memberId]) or
  /// one team member binding.
  ///
  /// Returns `this` unchanged when the row already matches, so a no-op persist
  /// never rewrites the file.
  AppSession withAcpSelection(
    AcpSessionSelection selection, {
    String? memberId,
  }) {
    final id = memberId?.trim() ?? '';
    if (id.isEmpty) {
      final mode = isAcp ? selection.mode.trim() : '';
      final config = isAcp ? selection.config : const <String, String>{};
      if (acpMode == mode && mapEquals(acpConfig, config)) return this;
      return copyWith(acpMode: mode, acpConfig: config);
    }
    var changed = false;
    final next = <SessionMemberBinding>[];
    for (final binding in members) {
      if (binding.rosterMemberId != id) {
        next.add(binding);
        continue;
      }
      final patched = binding.withAcpSelection(selection);
      changed = changed || !identical(patched, binding);
      next.add(patched);
    }
    if (!changed) return this;
    return copyWith(members: next);
  }

  final AppSessionLaunchState launchState;
  final int createdAt;
  final int updatedAt;
  final bool pinned;
  final int sortOrder;

  /// Expert Hub discovery key when this personal session summons an expert.
  final String expertKey;

  /// Session-scoped continue chrome: permission + per-member model overrides.
  final SessionContinueOverrides continueOverrides;

  final bool archived;

  /// What this session is for; only teamGeneration sessions carry a non-empty
  /// [workflowId].
  final SessionPurpose purpose;

  /// Workflow this session belongs to (builder sessions only; otherwise '').
  final String workflowId;

  /// Launch protocol for this session (`tui` or `acp`).
  final AgentProtocol protocol;

  bool get isAcp => protocol == AgentProtocol.acp;

  /// Durable ACP compose permission. Forced to [LaunchSecurityPolicy.fullAccess]
  /// when [isAcp] is false. Missing JSON key → fullAccess.
  final LaunchSecurityPolicy acpPermission;

  /// True when this session has no team roster (Simple / unteamed).
  bool get isSimple => sessionTeam.trim().isEmpty;

  /// Denormalized Simple launch identity. Throws if this is a team session.
  /// Provider is returned as stored; legacy rows with an empty provider can be
  /// back-filled via [SimpleLaunchIdentity.withOfficialDefaultProvider] at the
  /// connect seam (the model never switches on [AgentId]).
  SimpleLaunchIdentity get simpleIdentity {
    if (!isSimple) {
      throw StateError('simpleIdentity requires a Simple (unteamed) session');
    }
    final resolvedCli = cli ?? kDefaultAgentId;
    return SimpleLaunchIdentity(
      cli: resolvedCli,
      provider: provider.trim(),
      model: model.trim(),
      effort: effort.trim(),
      acpMode: acpMode.trim(),
      acpConfig: acpConfig,
      expertKey: expertKey.trim(),
      presetId: presetId.trim(),
    );
  }

  String resolveDisplayTitle(String whenDisplayEmpty) =>
      display.isNotEmpty ? display : whenDisplayEmpty;

  SessionMemberBinding? bindingFor(String rosterMemberId) {
    for (final binding in members) {
      if (binding.rosterMemberId == rosterMemberId) return binding;
    }
    return null;
  }

  SessionMemberBinding requireBinding(String rosterMemberId) =>
      bindingFor(rosterMemberId) ??
      (throw StateError('No task binding for roster member $rosterMemberId'));

  AppSession copyWith({
    String? sessionId,
    String? workspaceId,
    List<WorkspaceFolder>? folders,
    Map<String, String>? memberTargets,
    String? display,
    String? sessionTeam,
    String? profileId,
    String? cliTeamName,
    AgentId? cli,
    String? provider,
    String? model,
    String? effort,
    String? acpMode,
    Map<String, String>? acpConfig,
    String? presetId,
    List<SessionMemberBinding>? members,
    Map<String, String>? nativeSessionIds,
    AppSessionLaunchState? launchState,
    int? createdAt,
    int? updatedAt,
    bool? pinned,
    int? sortOrder,
    String? expertKey,
    SessionContinueOverrides? continueOverrides,
    bool? archived,
    SessionPurpose? purpose,
    String? workflowId,
    AgentProtocol? protocol,
    LaunchSecurityPolicy? acpPermission,
  }) {
    final nextPurpose = purpose ?? this.purpose;
    return AppSession(
      sessionId: sessionId ?? this.sessionId,
      workspaceId: workspaceId ?? this.workspaceId,
      folders: folders ?? this.folders,
      memberTargets: memberTargets ?? this.memberTargets,
      display: display ?? this.display,
      sessionTeam: sessionTeam ?? this.sessionTeam,
      profileId: profileId ?? this.profileId,
      cliTeamName: cliTeamName ?? this.cliTeamName,
      cli: cli ?? this.cli,
      provider: provider ?? this.provider,
      model: model ?? this.model,
      effort: effort ?? this.effort,
      acpMode: acpMode ?? this.acpMode,
      acpConfig: acpConfig ?? this.acpConfig,
      presetId: presetId ?? this.presetId,
      members: members ?? this.members,
      nativeSessionIds: nativeSessionIds ?? this.nativeSessionIds,
      launchState: launchState ?? this.launchState,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      pinned: pinned ?? this.pinned,
      sortOrder: sortOrder ?? this.sortOrder,
      expertKey: expertKey ?? this.expertKey,
      continueOverrides: continueOverrides ?? this.continueOverrides,
      archived: archived ?? this.archived,
      purpose: nextPurpose,
      workflowId: nextPurpose == SessionPurpose.teamGeneration
          ? (workflowId ?? this.workflowId).trim()
          : '',
      protocol: protocol ?? this.protocol,
      acpPermission: acpPermission ?? this.acpPermission,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'schemaVersion': 2,
      'sessionId': sessionId,
      'workspaceId': workspaceId,
      'folders': folders.map((f) => f.toJson()).toList(),
      if (memberTargets.isNotEmpty) 'memberTargets': memberTargets,
      'display': display,
      'sessionTeam': sessionTeam,
      if (profileId.isNotEmpty) 'profileId': profileId,
      if (cliTeamName.isNotEmpty) 'cliTeamName': cliTeamName,
      if (cli != null) 'cli': cli!.value,
      if (provider.isNotEmpty) 'provider': provider,
      if (model.isNotEmpty) 'model': model,
      if (effort.isNotEmpty) 'effort': effort,
      if (acpMode.isNotEmpty) 'acpMode': acpMode,
      if (acpConfig.isNotEmpty) 'acpConfig': acpConfig,
      if (presetId.isNotEmpty) 'presetId': presetId,
      if (members.isNotEmpty)
        'members': members.map((m) => m.toJson()).toList(),
      if (nativeSessionIds.isNotEmpty) 'nativeSessionIds': nativeSessionIds,
      'launchState': launchState.name,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
      'pinned': pinned,
      if (sortOrder != 0) 'sortOrder': sortOrder,
      if (expertKey.isNotEmpty) 'expertKey': expertKey,
      if (continueOverrides != const SessionContinueOverrides())
        'continueOverrides': continueOverrides.toJson(),
      if (archived) 'archived': archived,
      if (purpose != SessionPurpose.normal) 'purpose': purpose.value,
      if (workflowId.isNotEmpty) 'workflowId': workflowId,
      // Always persisted. Legacy files without this key fall back to the old
      // boolean `acp` flag, then to capability inference at the repository
      // load boundary.
      'protocol': protocol.name,
      if (isAcp)
        if (acpPermissionToJson(acpPermission) case final id?)
          'acpPermission': id,
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppSession &&
            runtimeType == other.runtimeType &&
            sessionId == other.sessionId &&
            workspaceId == other.workspaceId &&
            listEquals(folders, other.folders) &&
            mapEquals(memberTargets, other.memberTargets) &&
            display == other.display &&
            sessionTeam == other.sessionTeam &&
            profileId == other.profileId &&
            cliTeamName == other.cliTeamName &&
            cli == other.cli &&
            provider == other.provider &&
            model == other.model &&
            effort == other.effort &&
            acpMode == other.acpMode &&
            mapEquals(acpConfig, other.acpConfig) &&
            presetId == other.presetId &&
            listEquals(members, other.members) &&
            mapEquals(nativeSessionIds, other.nativeSessionIds) &&
            launchState == other.launchState &&
            createdAt == other.createdAt &&
            updatedAt == other.updatedAt &&
            pinned == other.pinned &&
            sortOrder == other.sortOrder &&
            expertKey == other.expertKey &&
            continueOverrides == other.continueOverrides &&
            archived == other.archived &&
            purpose == other.purpose &&
            workflowId == other.workflowId &&
            protocol == other.protocol &&
            acpPermission == other.acpPermission;
  }

  @override
  int get hashCode => Object.hashAll([
    sessionId,
    workspaceId,
    Object.hashAll(folders),
    Object.hashAll(memberTargets.entries),
    display,
    sessionTeam,
    profileId,
    cliTeamName,
    cli,
    provider,
    model,
    effort,
    acpMode,
    Object.hashAll(acpConfig.entries.map((e) => Object.hash(e.key, e.value))),
    presetId,
    Object.hashAll(members),
    Object.hashAll(
      nativeSessionIds.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    launchState,
    createdAt,
    updatedAt,
    pinned,
    sortOrder,
    expertKey,
    continueOverrides,
    archived,
    purpose,
    workflowId,
    protocol,
    acpPermission,
  ]);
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

/// Legacy documents predating the `protocol` key stored a boolean `acp` flag.
AgentProtocol? _legacyAcpProtocol(Object? value) => switch (value) {
  true => AgentProtocol.acp,
  false => AgentProtocol.tui,
  _ => null,
};
