import 'package:flutter/foundation.dart';
import 'package:teampilot_common/agent_id.dart';

export 'team_launch_config.dart';
export 'launch_security_policy.dart';

import 'agent_identity.dart';
import 'team_roster_slot.dart';

import '../utils/team/team_member_naming.dart';
import 'config_bundle.dart';
import 'launch_profile_kind.dart';
import 'workspace_icon_ref.dart';
import 'launch_profile.dart';

/// Legacy spellings of an identity that older builds could persist.
///
/// `qoder-cn` is the only identity whose canonical form differs from its enum
/// name, so data written as `qoderCn` (enum `.name`), `qoder_cn` (package
/// spelling) or `qodercn` (lowercased name) must still resolve instead of
/// becoming a distinct, unknown identity and silently falling back.
const Map<String, String> kLegacyAgentIdAliases = {
  'qodercn': 'qoder-cn',
  'qoder_cn': 'qoder-cn',
};

/// Backend CLI identity (`flashskyai`, `codex`, `claude`, `opencode`,
/// `cursor`, `gemini`, `codebuddy`, `antigravity`, `qoder`, or `qoder-cn`).
///
/// Behavior (launch support, display name, provider catalog, etc.) lives in
/// [CliToolRegistry] capabilities — not on this enum.
enum CliTool implements AgentIdentityRef {
  claude('claude'),
  codex('codex'),
  flashskyai('flashskyai'),
  opencode('opencode'),
  cursor('cursor'),
  gemini('gemini'),
  codebuddy('codebuddy'),
  antigravity('antigravity'),
  qoder('qoder'),
  qoderCn('qoder-cn'),
  grok('grok');

  const CliTool(this.value);

  @override
  final String value;

  /// Decodes a value that is expected to name a registered CLI (e.g. a
  /// dropdown item). Unlike [parse], an unrecognized non-empty value is a
  /// programming error: silently relabelling it as claude would hide a missing
  /// enum value. Debug builds trip the assert; release keeps the fallback.
  static CliTool decode(Object? raw) {
    final parsed = tryParse(raw?.toString());
    assert(
      parsed != null || raw == null || raw.toString().trim().isEmpty,
      'CliTool.decode("$raw") matched no registered CLI; falling back to '
      'claude. Add the identity to CliTool or use parse() for persisted data.',
    );
    return parsed ?? claude;
  }

  static CliTool? tryParse(String? raw) {
    final trimmed = raw?.trim().toLowerCase();
    if (trimmed == null || trimmed.isEmpty) return null;
    final normalized = kLegacyAgentIdAliases[trimmed] ?? trimmed;
    for (final cli in CliTool.values) {
      if (cli.value == normalized) return cli;
    }
    return null;
  }

  /// Tolerant decode for persisted data: an unknown or missing value falls
  /// back to [fallback] (or claude) so one unreadable row cannot break loading.
  /// Prefer [decode] for values the app itself produced (dropdown items).
  static CliTool parse(Object? raw, {CliTool? fallback}) {
    return tryParse(raw?.toString()) ?? fallback ?? CliTool.claude;
  }
}

/// Single source of truth for the "default CLI" fallback. Tied to the
/// generated `AgentManifest(defaultId:)` via the contract test in
/// `app_agent_registry_test.dart`. The `CliTool -> AgentId` identity migration
/// (Spec 10.5+) replaces this constant with an `AgentId`.
const CliTool kDefaultCli = CliTool.claude;

/// 团队协调模式：native = 单 CLI 原生团队（须注册 [TeamBehaviorCapability]）；
/// mixed = 混合 CLI 走 TeamBus。
enum TeamMode {
  native('native'),
  mixed('mixed');

  const TeamMode(this.value);

  final String value;

  static TeamMode decode(Object? raw) => tryParse(raw?.toString()) ?? native;

  static TeamMode? tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    if (normalized == null || normalized.isEmpty) return null;
    for (final mode in TeamMode.values) {
      if (mode.value == normalized) return mode;
    }
    return null;
  }
}

@immutable
class TeamMemberConfig {
  const TeamMemberConfig({
    /// CLI / roster key ([TeamMemberNaming.slugMemberName]); stable after create.
    required this.id,

    /// Sidebar and forms; may contain spaces; not passed to CLI flags.
    required this.name,
    this.provider = '',
    this.model = '',
    this.agent = '',
    this.agentType = '',
    this.capabilities = const {},
    this.extraArgs = '',
    this.responsibilities = '',
    this.playbook = '',
    this.joinedAt = 0,
    this.cli,
    this.effort = '',
    this.replicas = 1,
    this.forceWaitBeforeStop,
    this.activePresetId,
  });

  factory TeamMemberConfig.fromJson(Map<String, Object?> json) {
    final name = json['name'] as String? ?? '';
    final rawId = json['id'] as String? ?? name;
    final id =
        TeamMemberNaming.isTeamLeadName(rawId) ||
            TeamMemberNaming.isTeamLeadName(name)
        ? TeamMemberNaming.teamLeadName
        : TeamMemberNaming.slugMemberName(rawId);
    final displayName = name.trim().isEmpty ? id : name;
    return TeamMemberConfig(
      id: id,
      name: displayName,
      provider: json['provider'] as String? ?? '',
      model: json['model'] as String? ?? '',
      agent: json['agent'] as String? ?? '',
      agentType: json['agentType'] as String? ?? '',
      capabilities: {
        for (final c in (json['capabilities'] as List?) ?? const [])
          if (c is String && c.trim().isNotEmpty) c.trim(),
      },
      extraArgs: json['extraArgs'] as String? ?? '',
      responsibilities: json['responsibilities'] as String? ?? '',
      playbook: json['playbook'] as String? ?? '',
      joinedAt: (json['joinedAt'] as num?)?.toInt() ?? 0,
      cli: tryDecodeAgentId(json['cli']),
      effort: json['effort'] as String? ?? '',
      replicas: (json['replicas'] as num?)?.toInt() ?? 1,
      forceWaitBeforeStop: json['forceWaitBeforeStop'] is bool
          ? json['forceWaitBeforeStop'] as bool
          : null,
      activePresetId: json['activePresetId'] as String?,
    );
  }

  final String id;
  final String name;
  final String provider;
  final String model;
  final String agent;

  /// Claude roster `agentType` (role name); falls back to [agent] then [name].
  final String agentType;

  /// Capability tags used by TeamBus task routing (mixed mode). Empty ⇒ derived
  /// from [agentType]/[agent] in [TeammateRosterProfile]. Subset-matched against
  /// a task's required capabilities.
  final Set<String> capabilities;
  final String extraArgs;

  /// 职责层：声明这个角色是谁、负责什么（WHAT）。写入 role.md 的 Responsibilities 段。
  final String responsibilities;

  /// 工作方法层：声明这个角色具体怎么干活（HOW）——自由文本 SOP，可软引用 skill，
  /// 但不绑定 skill 目录。写入 role.md 的 Working method 段，与 [responsibilities] 平级、语义不同。
  final String playbook;

  final int joinedAt;

  /// 成员 CLI 覆盖（仅 mixed 模式生效）；null 回退 [TeamProfile.cli]。
  final AgentId? cli;

  /// Optional per-member effort override (`effortLevel` / `model_reasoning_effort`).
  final String effort;

  /// Fixed instance/pool size for this member type (mixed-mode replicas).
  /// `1` (default) = a singleton; `> 1` = an interchangeable pool. See
  /// [MemberInstance] / `expandTeamRoster`.
  final int replicas;

  /// 成员级 [TeamProfile.forceWaitBeforeStop] 覆盖（null=未设，回退 CLI 默认/团队值）。
  /// 见 [effectiveForceWaitBeforeStop]。
  final bool? forceWaitBeforeStop;

  /// Active preset id for this member.
  /// - `null` ⇒ member uses custom config (no preset).
  /// - `TeamProfile.inheritPresetId` ⇒ inherits the team's [TeamProfile.activePresetId].
  /// - any other value ⇒ member has an explicit preset override.
  final String? activePresetId;

  /// Whether this member inherits the team's active preset ([TeamProfile.activePresetId]).
  bool get inheritsTeamPreset => activePresetId == TeamProfile.inheritPresetId;

  /// Whether this member has an explicit, non-inherit preset id.
  bool get hasExplicitPreset =>
      activePresetId != null && activePresetId != TeamProfile.inheritPresetId;

  /// Whether this member uses fully custom config (no preset at all).
  bool get usesCustomConfig => activePresetId == null;

  /// turn 结束时是否强制把该成员推回 `wait_for_message`（mixed 协议）。优先级：
  /// 成员显式覆盖 [forceWaitBeforeStop] > CLI 无法等待时硬关 > 团队开关
  /// （[TeamProfile.forceWaitBeforeStop]，默认关闭）。
  ///
  /// [cliDefault] false 表示门铃 CLI（cursor）无法阻塞在 `wait_for_message`
  /// （MCP 工具约 60s 硬限），即使团队开关打开也不等待，改由门铃投递。
  bool effectiveForceWaitBeforeStop(TeamProfile team, {bool? cliDefault}) {
    if (forceWaitBeforeStop != null) return forceWaitBeforeStop!;
    if (cliDefault == false) return false;
    return team.forceWaitBeforeStop;
  }

  bool get isValid => name.trim().isNotEmpty;

  TeamMemberConfig copyWith({
    String? id,
    String? name,
    String? provider,
    String? model,
    String? agent,
    String? agentType,
    Set<String>? capabilities,
    String? extraArgs,
    String? responsibilities,
    String? playbook,
    int? joinedAt,
    AgentId? cli,
    bool updateCli = false,
    String? effort,
    bool updateEffort = false,
    int? replicas,
    bool? forceWaitBeforeStop,
    bool updateForceWaitBeforeStop = false,
    String? activePresetId,
    bool updateActivePresetId = false,
  }) {
    return TeamMemberConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      provider: provider ?? this.provider,
      model: model ?? this.model,
      agent: agent ?? this.agent,
      agentType: agentType ?? this.agentType,
      capabilities: capabilities ?? this.capabilities,
      extraArgs: extraArgs ?? this.extraArgs,
      responsibilities: responsibilities ?? this.responsibilities,
      playbook: playbook ?? this.playbook,
      joinedAt: joinedAt ?? this.joinedAt,
      cli: updateCli ? cli : this.cli,
      effort: updateEffort ? (effort ?? '') : this.effort,
      replicas: replicas ?? this.replicas,
      forceWaitBeforeStop: updateForceWaitBeforeStop
          ? forceWaitBeforeStop
          : this.forceWaitBeforeStop,
      activePresetId: updateActivePresetId
          ? activePresetId
          : this.activePresetId,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'name': name,
      'provider': provider,
      'model': model,
      'agent': agent,
      if (agentType.isNotEmpty) 'agentType': agentType,
      if (capabilities.isNotEmpty) 'capabilities': capabilities.toList(),
      'extraArgs': extraArgs,
      'responsibilities': responsibilities,
      if (playbook.isNotEmpty) 'playbook': playbook,
      'joinedAt': joinedAt,
      if (cli != null) 'cli': cli!.value,
      if (effort.isNotEmpty) 'effort': effort,
      if (replicas != 1) 'replicas': replicas,
      if (forceWaitBeforeStop != null)
        'forceWaitBeforeStop': forceWaitBeforeStop,
      if (activePresetId != null) 'activePresetId': activePresetId,
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is TeamMemberConfig &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            name == other.name &&
            provider == other.provider &&
            model == other.model &&
            agent == other.agent &&
            agentType == other.agentType &&
            capabilities.length == other.capabilities.length &&
            capabilities.containsAll(other.capabilities) &&
            extraArgs == other.extraArgs &&
            responsibilities == other.responsibilities &&
            playbook == other.playbook &&
            joinedAt == other.joinedAt &&
            cli == other.cli &&
            effort == other.effort &&
            replicas == other.replicas &&
            forceWaitBeforeStop == other.forceWaitBeforeStop &&
            activePresetId == other.activePresetId;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    provider,
    model,
    agent,
    agentType,
    Object.hashAllUnordered(capabilities),
    extraArgs,
    responsibilities,
    playbook,
    joinedAt,
    cli,
    effort,
    replicas,
    forceWaitBeforeStop,
    activePresetId,
  );
}

@immutable
class TeamProfile implements LaunchProfile {
  /// Sentinel value for [TeamMemberConfig.activePresetId] meaning "inherit the
  /// team's [activePresetId]".
  static const inheritPresetId = '__inherit__';

  const TeamProfile({
    required this.id,
    required this.name,
    this.description = '',
    this.extraArgs = '',
    this.roster = const [],
    this.members = const [],
    this.skillIds = const [],
    this.pluginIds = const [],
    this.mcpServerIds = const [],
    this.hookIds = const [],
    this.providerIdsByTool = const {},
    this.modelsByTool = const {},
    this.cli = kDefaultAgentId,
    this.teamMode = TeamMode.native,
    this.createdAt = 0,
    this.sortOrder = 0,
    this.loop,
    this.claudeTeammateMode = 'in-process',
    this.cliEffortLevels = const {},
    this.autoLaunchMembers,
    this.forceTeamLeadDelegateMode = true,
    this.forceWaitBeforeStop = false,
    this.activePresetId,
    this.hubSourceKey,
  });

  static bool decodeForceTeamLeadDelegateMode(Object? raw) =>
      _decodeDefaultTrueBool(raw);

  static bool decodeForceWaitBeforeStop(Object? raw) {
    if (raw == null) return false;
    if (raw is bool) return raw;
    if (raw is String) {
      return raw.trim().toLowerCase() == 'true';
    }
    return false;
  }

  static bool _decodeDefaultTrueBool(Object? raw) {
    if (raw == null) return true;
    if (raw is bool) return raw;
    if (raw is String) {
      return raw.trim().toLowerCase() == 'true';
    }
    return false;
  }

  static List<String> decodeSkillIds(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  static List<String> decodePluginIds(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  static List<String> decodeMcpServerIds(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  static List<String> decodeHookIds(Object? raw) => decodeMcpServerIds(raw);

  /// `--loop` for `--team` mode: `true` / `false`; otherwise returns null.
  static bool? decodeLoop(Object? raw) {
    if (raw == null) return null;
    if (raw is bool) return raw;
    if (raw is String) {
      final s = raw.trim().toLowerCase();
      if (s == 'true') return true;
      if (s == 'false') return false;
    }
    return null;
  }

  factory TeamProfile.fromJson(Map<String, Object?> json) {
    final rawRoster = json['roster'];
    final roster = rawRoster is List
        ? rawRoster
              .whereType<Map>()
              .map(
                (item) =>
                    TeamRosterSlot.fromJson(Map<String, Object?>.from(item)),
              )
              .toList(growable: false)
        : const <TeamRosterSlot>[];

    final name = json['name'] as String? ?? '';
    return TeamProfile(
      id: TeamMemberNaming.slugTeamId(json['id'] as String? ?? name),
      name: name,
      description: json['description'] as String? ?? '',
      extraArgs: json['extraArgs'] as String? ?? '',
      roster: roster,
      skillIds: decodeSkillIds(json['skillIds']),
      pluginIds: decodePluginIds(json['pluginIds']),
      mcpServerIds: decodeMcpServerIds(json['mcpServerIds']),
      hookIds: decodeHookIds(json['hookIds']),
      providerIdsByTool: _decodeProviderIdsByTool(json['providerIdsByTool']),
      modelsByTool: _decodeProviderIdsByTool(json['modelsByTool']),
      cli: json.containsKey('cli')
          ? decodeAgentId(json['cli'], fallback: kDefaultCli.value)
          : kDefaultCli.agentId,
      teamMode: TeamMode.decode(json['teamMode']),
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      loop: decodeLoop(json['loop']),
      claudeTeammateMode: json['claudeTeammateMode'] as String? ?? 'in-process',
      cliEffortLevels: _decodeProviderIdsByTool(json['cliEffortLevels']),
      autoLaunchMembers: json['autoLaunchMembers'] as bool?,
      forceTeamLeadDelegateMode: decodeForceTeamLeadDelegateMode(
        json['forceTeamLeadDelegateMode'],
      ),
      forceWaitBeforeStop: decodeForceWaitBeforeStop(
        json['forceWaitBeforeStop'],
      ),
      activePresetId: json['activePresetId'] as String?,
      hubSourceKey: () {
        final raw = json['hubSourceKey'] as String?;
        final trimmed = raw?.trim() ?? '';
        return trimmed.isEmpty ? null : trimmed;
      }(),
    );
  }

  static Map<String, String> _decodeProviderIdsByTool(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final entry in raw.entries)
        if (entry.key is String &&
            entry.value != null &&
            entry.value.toString().trim().isNotEmpty)
          entry.key as String: entry.value.toString().trim(),
    };
  }

  /// Team-level effort for [cli], or empty when unset (the CLI's
  /// [ProviderCapability.defaultEffort] supplies the launch fallback).
  String effortForCli(AgentId cli) => cliEffortLevels[cli.value]?.trim() ?? '';

  /// App-level provider id for [cli] from team custom defaults.
  String providerForCli(AgentId cli) =>
      providerIdsByTool[cli.value]?.trim() ?? '';

  /// Model id for [cli] from team custom defaults.
  String modelForCli(AgentId cli) => modelsByTool[cli.value]?.trim() ?? '';

  /// Whether team custom defaults include a provider for [cli].
  bool hasCustomLaunchDefaultsFor(AgentId cli) =>
      providerForCli(cli).isNotEmpty;

  /// Whether the team has a preset reference or custom launch defaults for [cli].
  bool hasLaunchDefaultsFor(AgentId cli, {required bool presetExists}) =>
      (activePresetId != null && presetExists) ||
      hasCustomLaunchDefaultsFor(cli);

  TeamProfile withLaunchDefaultsForCli({
    required AgentId cli,
    required String providerId,
    required String model,
    required String effort,
  }) {
    final trimmedProvider = providerId.trim();
    final trimmedModel = model.trim();
    final nextProviders = Map<String, String>.from(providerIdsByTool);
    final nextModels = Map<String, String>.from(modelsByTool);
    if (trimmedProvider.isEmpty) {
      nextProviders.remove(cli.value);
    } else {
      nextProviders[cli.value] = trimmedProvider;
    }
    if (trimmedModel.isEmpty) {
      nextModels.remove(cli.value);
    } else {
      nextModels[cli.value] = trimmedModel;
    }
    return withEffortForCli(
      cli,
      effort,
    ).copyWith(providerIdsByTool: nextProviders, modelsByTool: nextModels);
  }

  TeamProfile withEffortForCli(AgentId cli, String effort) {
    final trimmed = effort.trim();
    final next = Map<String, String>.from(cliEffortLevels);
    if (trimmed.isEmpty) {
      next.remove(cli.value);
    } else {
      next[cli.value] = trimmed;
    }
    return copyWith(cliEffortLevels: next);
  }

  /// Canonical slug ([TeamMemberNaming.slugTeamId]); used for paths and [AppSession.sessionTeam].
  @override
  final String id;
  final String name;
  final String description;
  final String extraArgs;

  /// Persisted expert references for this team.
  final List<TeamRosterSlot> roster;

  /// Runtime roster resolved from [roster] at load/connect; not persisted.
  final List<TeamMemberConfig> members;

  /// Manifest [Skill.id] values enabled for this team.
  final List<String> skillIds;

  /// `Plugin.id` values enabled for this team (mirrors [skillIds]).
  final List<String> pluginIds;

  /// [McpServer.id] values enabled for this team.
  final List<String> mcpServerIds;

  /// Global hook library ids enabled for this team.
  final List<String> hookIds;

  /// App-level provider id per tool (`flashskyai`, `codex`, `claude`).
  final Map<String, String> providerIdsByTool;

  /// Default model id per CLI tool for team-level custom launch defaults.
  final Map<String, String> modelsByTool;

  /// CLI backend for this team. Set at creation; not user-editable afterward.
  final AgentId cli;

  /// 协调模式（默认 native；老 team 无此字段时回退 native）。
  final TeamMode teamMode;
  final int createdAt;

  /// Sidebar display order; 0 means unset (fall back to [createdAt]).
  final int sortOrder;

  /// When non-null, launch passes `--loop true` or `--loop false` (team mode).
  final bool? loop;

  /// Claude `settings.json` `teammateMode` (`in-process`, `tmux`, …).
  final String claudeTeammateMode;

  /// Per-CLI effort defaults (`claude` → effortLevel, `codex` → reasoning effort).
  final Map<String, String> cliEffortLevels;

  /// When non-null, overrides global session pref for auto-launching members.
  final bool? autoLaunchMembers;

  /// When true, team-lead tab blocks Bash/Read/Edit/Write/etc. via PreToolUse hooks.
  final bool forceTeamLeadDelegateMode;

  /// mixed 模式:成员 turn 结束时,Stop hook 是否把它推回 `wait_for_message`
  /// (永不主动结束 turn)。false 时允许成员"休息"(正常停止)。`/idle` 仅回应该
  /// 决策,不触发 [TeamBus.onMemberIdle]。
  final bool forceWaitBeforeStop;

  /// Active preset id for this team. `null` means no preset is active.
  final String? activePresetId;

  /// Hub catalog source key when cloned from Team Hub (e.g. `owner/repo/slug`).
  final String? hubSourceKey;

  @override
  LaunchProfileKind get kind => LaunchProfileKind.team;

  @override
  String get display => name;

  @override
  WorkspaceIconRef get icon => WorkspaceIconRef.auto;

  @override
  ConfigBundle get bundle => ConfigBundle(
    skillIds: skillIds,
    pluginIds: pluginIds,
    mcpServerIds: mcpServerIds,
    hookIds: hookIds,
  );

  bool get isValid => name.trim().isNotEmpty;

  TeamProfile copyWith({
    String? id,
    String? name,
    String? description,
    String? extraArgs,
    List<TeamRosterSlot>? roster,
    List<TeamMemberConfig>? members,
    List<String>? skillIds,
    List<String>? pluginIds,
    List<String>? mcpServerIds,
    List<String>? hookIds,
    Map<String, String>? providerIdsByTool,
    Map<String, String>? modelsByTool,
    AgentId? cli,
    TeamMode? teamMode,
    int? createdAt,
    int? sortOrder,
    bool? loop,
    bool updateLoop = false,
    String? claudeTeammateMode,
    Map<String, String>? cliEffortLevels,
    bool? autoLaunchMembers,
    bool updateAutoLaunchMembers = false,
    bool? forceTeamLeadDelegateMode,
    bool updateForceTeamLeadDelegateMode = false,
    bool? forceWaitBeforeStop,
    bool updateForceWaitBeforeStop = false,
    String? activePresetId,
    bool updateActivePresetId = false,
    String? hubSourceKey,
    bool updateHubSourceKey = false,
  }) {
    return TeamProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      extraArgs: extraArgs ?? this.extraArgs,
      roster: roster ?? this.roster,
      members: members ?? this.members,
      skillIds: skillIds ?? this.skillIds,
      pluginIds: pluginIds ?? this.pluginIds,
      mcpServerIds: mcpServerIds ?? this.mcpServerIds,
      hookIds: hookIds ?? this.hookIds,
      providerIdsByTool: providerIdsByTool ?? this.providerIdsByTool,
      modelsByTool: modelsByTool ?? this.modelsByTool,
      cli: cli ?? this.cli,
      teamMode: teamMode ?? this.teamMode,
      createdAt: createdAt ?? this.createdAt,
      sortOrder: sortOrder ?? this.sortOrder,
      loop: updateLoop ? loop : this.loop,
      claudeTeammateMode: claudeTeammateMode ?? this.claudeTeammateMode,
      cliEffortLevels: cliEffortLevels ?? this.cliEffortLevels,
      autoLaunchMembers: updateAutoLaunchMembers
          ? autoLaunchMembers
          : this.autoLaunchMembers,
      forceTeamLeadDelegateMode: updateForceTeamLeadDelegateMode
          ? (forceTeamLeadDelegateMode ?? true)
          : this.forceTeamLeadDelegateMode,
      forceWaitBeforeStop: updateForceWaitBeforeStop
          ? (forceWaitBeforeStop ?? false)
          : this.forceWaitBeforeStop,
      activePresetId: updateActivePresetId
          ? activePresetId
          : this.activePresetId,
      hubSourceKey: updateHubSourceKey ? hubSourceKey : this.hubSourceKey,
    );
  }

  @override
  Map<String, Object?> toJson() {
    return {
      'id': id,
      'kind': kind.value,
      'name': name,
      if (description.isNotEmpty) 'description': description,
      'extraArgs': extraArgs,
      'roster': roster.map((slot) => slot.toJson()).toList(),
      if (skillIds.isNotEmpty) 'skillIds': skillIds,
      if (pluginIds.isNotEmpty) 'pluginIds': pluginIds,
      if (mcpServerIds.isNotEmpty) 'mcpServerIds': mcpServerIds,
      if (hookIds.isNotEmpty) 'hookIds': hookIds,
      if (providerIdsByTool.isNotEmpty) 'providerIdsByTool': providerIdsByTool,
      if (modelsByTool.isNotEmpty) 'modelsByTool': modelsByTool,
      'cli': cli.value,
      if (teamMode != TeamMode.native) 'teamMode': teamMode.value,
      'createdAt': createdAt,
      if (sortOrder > 0) 'sortOrder': sortOrder,
      if (loop != null) 'loop': loop!,
      if (claudeTeammateMode != 'in-process')
        'claudeTeammateMode': claudeTeammateMode,
      if (cliEffortLevels.isNotEmpty) 'cliEffortLevels': cliEffortLevels,
      if (autoLaunchMembers != null) 'autoLaunchMembers': autoLaunchMembers!,
      if (forceTeamLeadDelegateMode)
        'forceTeamLeadDelegateMode': forceTeamLeadDelegateMode,
      if (forceWaitBeforeStop) 'forceWaitBeforeStop': forceWaitBeforeStop,
      if (activePresetId != null) 'activePresetId': activePresetId,
      if (hubSourceKey != null && hubSourceKey!.isNotEmpty)
        'hubSourceKey': hubSourceKey,
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is TeamProfile &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            name == other.name &&
            description == other.description &&
            extraArgs == other.extraArgs &&
            listEquals(roster, other.roster) &&
            listEquals(members, other.members) &&
            listEquals(skillIds, other.skillIds) &&
            listEquals(pluginIds, other.pluginIds) &&
            listEquals(mcpServerIds, other.mcpServerIds) &&
            listEquals(hookIds, other.hookIds) &&
            mapEquals(providerIdsByTool, other.providerIdsByTool) &&
            mapEquals(modelsByTool, other.modelsByTool) &&
            cli == other.cli &&
            teamMode == other.teamMode &&
            createdAt == other.createdAt &&
            sortOrder == other.sortOrder &&
            loop == other.loop &&
            claudeTeammateMode == other.claudeTeammateMode &&
            mapEquals(cliEffortLevels, other.cliEffortLevels) &&
            autoLaunchMembers == other.autoLaunchMembers &&
            forceTeamLeadDelegateMode == other.forceTeamLeadDelegateMode &&
            forceWaitBeforeStop == other.forceWaitBeforeStop &&
            activePresetId == other.activePresetId &&
            hubSourceKey == other.hubSourceKey;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    description,
    extraArgs,
    Object.hashAll(roster),
    Object.hashAll(members),
    Object.hashAll(skillIds),
    Object.hashAll(pluginIds),
    Object.hashAll(mcpServerIds),
    Object.hashAll(hookIds),
    Object.hash(
      Object.hashAll(providerIdsByTool.entries),
      Object.hashAll(modelsByTool.entries),
    ),
    cli,
    teamMode,
    createdAt,
    sortOrder,
    loop,
    Object.hash(
      claudeTeammateMode,
      Object.hashAll(cliEffortLevels.entries),
      autoLaunchMembers,
      forceTeamLeadDelegateMode,
      forceWaitBeforeStop,
      activePresetId,
      hubSourceKey,
    ),
  );
}
