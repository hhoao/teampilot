import 'package:teampilot_common/agent_id.dart';

import '../../models/agent_identity.dart';
import '../../models/app_session.dart';
import '../../models/cli_preset.dart';
import '../../models/team_config.dart';
import '../chat/session/session_member_cli_resolver.dart';

/// Team-level default launch package (preset or custom defaults).
class TeamLaunchBundle {
  const TeamLaunchBundle({
    required this.cli,
    required this.provider,
    required this.model,
    required this.effort,
    this.sourcePreset,
  });

  final AgentId cli;
  final String provider;
  final String model;
  final String effort;
  final CliPreset? sourcePreset;

  bool get isConfigured => provider.trim().isNotEmpty;
}

enum MemberLaunchMode {
  /// Full team default: CLI, provider, model, effort from [TeamLaunchBundle].
  inheritTeam,

  /// Member-selected global preset.
  memberPreset,

  /// Member-owned provider / model / effort / CLI (mixed); no team fallback.
  custom,
}

/// Resolved launch configuration for one roster member.
class MemberLaunchResolution {
  const MemberLaunchResolution({
    required this.mode,
    required this.cli,
    required this.provider,
    required this.model,
    required this.effort,
    this.sourcePreset,
  });

  final MemberLaunchMode mode;
  final AgentId cli;
  final String provider;
  final String model;
  final String effort;
  final CliPreset? sourcePreset;

  bool get isConfigured => provider.trim().isNotEmpty;
}

/// Resolves the team's default launch package.
TeamLaunchBundle resolveTeamLaunchBundle({
  required TeamProfile team,
  required List<CliPreset> globalPresets,
}) {
  final normalized = team.normalizedLaunchConfig();

  if (teamLaunchShape(normalized) == TeamLaunchShape.preset) {
    final presetId = normalized.activePresetId!.trim();
    final preset = _findPreset(presetId, globalPresets);
    if (preset != null) {
      return TeamLaunchBundle(
        cli: preset.cli,
        provider: preset.provider,
        model: preset.model,
        effort: preset.effort,
        sourcePreset: preset,
      );
    }
    return TeamLaunchBundle(
      cli: normalized.cli,
      provider: '',
      model: '',
      effort: '',
    );
  }

  final cli = normalized.cli;
  return TeamLaunchBundle(
    cli: cli,
    provider: normalized.providerForCli(cli),
    model: normalized.modelForCli(cli),
    effort: normalized.effortForCli(cli),
  );
}

/// Resolves member launch config for staging, validation, and PTY spawn.
///
/// - [MemberLaunchMode.inheritTeam]: entire [resolveTeamLaunchBundle].
/// - [MemberLaunchMode.memberPreset]: member's explicit preset.
/// - [MemberLaunchMode.custom]: member flat fields only (mixed requires [TeamMemberConfig.cli]).
MemberLaunchResolution resolveMemberLaunch({
  required TeamProfile team,
  required TeamMemberConfig member,
  required List<CliPreset> globalPresets,
}) {
  if (member.inheritsTeamPreset) {
    final bundle = resolveTeamLaunchBundle(
      team: team,
      globalPresets: globalPresets,
    );
    return MemberLaunchResolution(
      mode: MemberLaunchMode.inheritTeam,
      cli: bundle.cli,
      provider: bundle.provider,
      model: bundle.model,
      effort: bundle.effort,
      sourcePreset: bundle.sourcePreset,
    );
  }

  if (member.hasExplicitPreset) {
    final preset = _findPreset(member.activePresetId!, globalPresets);
    if (preset != null) {
      return MemberLaunchResolution(
        mode: MemberLaunchMode.memberPreset,
        cli: preset.cli,
        provider: preset.provider,
        model: preset.model,
        effort: preset.effort,
        sourcePreset: preset,
      );
    }
  }

  final cli = _customMemberCli(team, member);
  return MemberLaunchResolution(
    mode: MemberLaunchMode.custom,
    cli: cli,
    provider: member.provider.trim(),
    model: member.model.trim(),
    effort: member.effort.trim(),
  );
}

AgentId _customMemberCli(TeamProfile team, TeamMemberConfig member) {
  if (team.teamMode == TeamMode.mixed) {
    return member.cli ?? team.cli;
  }
  return team.cli;
}

/// Applies [resolveMemberLaunch] for config staging and launch.
TeamMemberConfig memberForLaunch({
  required TeamProfile team,
  required TeamMemberConfig member,
  required List<CliPreset> globalPresets,
}) {
  final resolved = resolveMemberLaunch(
    team: team,
    member: member,
    globalPresets: globalPresets,
  );
  return member.copyWith(
    provider: resolved.provider,
    model: resolved.model,
    effort: resolved.effort,
    updateEffort: true,
    cli: team.teamMode == TeamMode.mixed ? resolved.cli : null,
    updateCli: team.teamMode == TeamMode.mixed,
  );
}

/// Resolves every valid roster member for team launch staging.
List<TeamMemberConfig> resolveTeamRosterForLaunch({
  required TeamProfile team,
  required Iterable<TeamMemberConfig> members,
  required List<CliPreset> globalPresets,
}) {
  return [
    for (final member in members)
      if (member.isValid)
        memberForLaunch(
          team: team,
          member: member,
          globalPresets: globalPresets,
        )
      else
        member,
  ];
}

/// Launch CLI for [member] (single entry point for spawn / adapters).
CliTool memberLaunchCli({
  required TeamProfile team,
  required TeamMemberConfig member,
  required List<CliPreset> globalPresets,
}) {
  return legacyCliOf(
    resolveMemberLaunch(
      team: team,
      member: member,
      globalPresets: globalPresets,
    ).cli,
  );
}

/// Session-aware launch CLI: prefers [SessionMemberBinding.cli] when set.
///
/// Use when a persisted [session] exists. Preview / create paths that only
/// have a live profile should keep calling [memberLaunchCli].
CliTool sessionMemberLaunchCli({
  required AppSession? session,
  required TeamProfile team,
  required TeamMemberConfig member,
  List<CliPreset> globalPresets = const [],
}) {
  return SessionMemberCliResolver.resolve(
    persistedSession: session,
    team: team,
    memberId: member.id,
    globalPresets: globalPresets,
    cliForMember: (t, id, {List<CliPreset> globalPresets = const []}) {
      final m = id == member.id
          ? member
          : () {
              for (final x in t.members) {
                if (x.id == id) return x;
              }
              return null;
            }();
      if (m != null) {
        return memberLaunchCli(
          team: t,
          member: m,
          globalPresets: globalPresets,
        );
      }
      return legacyCliOf(t.cli);
    },
  );
}

/// Presets whose [CliPreset.cli] matches [catalogCli].
List<CliPreset> presetsForCli(List<CliPreset> allPresets, CliTool catalogCli) {
  return allPresets
      .where((p) => legacyCliOf(p.cli) == catalogCli)
      .toList(growable: false);
}

/// Compose-cascade presets submenu order: most recently used first.
///
/// Never-used presets (`lastUsedAt == 0`) keep their relative input order and
/// sort after any used preset. Equal timestamps keep input order (stable).
List<CliPreset> presetsByRecentUse(List<CliPreset> presets) {
  if (presets.length < 2) return List<CliPreset>.from(presets);
  final indexed = [
    for (var i = 0; i < presets.length; i++) (index: i, preset: presets[i]),
  ];
  indexed.sort((a, b) {
    final byUsed = b.preset.lastUsedAt.compareTo(a.preset.lastUsedAt);
    if (byUsed != 0) return byUsed;
    return a.index.compareTo(b.index);
  });
  return [for (final entry in indexed) entry.preset];
}

/// Presets for a team-level picker.
///
/// [TeamMode.mixed]: all global presets (each carries its own CLI).
/// [TeamMode.native]: presets for [team.cli] only.
List<CliPreset> teamPresetPickerItems({
  required TeamProfile team,
  required List<CliPreset> allPresets,
}) {
  if (team.teamMode == TeamMode.mixed) {
    final items = List<CliPreset>.from(allPresets);
    items.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return items;
  }
  return presetsForCli(allPresets, legacyCliOf(team.cli));
}

/// Launch CLI from a member record staged by [memberForLaunch] (mixed members
/// carry resolved CLI on [TeamMemberConfig.cli]).
CliTool stagedMemberLaunchCli(TeamProfile team, TeamMemberConfig stagedMember) {
  return team.teamMode == TeamMode.mixed
      ? legacyCliOf(stagedMember.cli ?? team.cli)
      : legacyCliOf(team.cli);
}

CliPreset? presetById(String id, List<CliPreset> presets) {
  return _findPreset(id.trim(), presets);
}

/// CLI for a pinned global preset id (landing compose, automation, etc.).
CliTool? cliForPresetId(String? presetId, List<CliPreset> globalPresets) {
  final preset = presetById(presetId ?? '', globalPresets);
  return preset == null ? null : legacyCliOf(preset.cli);
}

CliPreset? _findPreset(String id, List<CliPreset> presets) {
  if (id.isEmpty) return null;
  for (final p in presets) {
    if (p.id == id) return p;
  }
  return null;
}
