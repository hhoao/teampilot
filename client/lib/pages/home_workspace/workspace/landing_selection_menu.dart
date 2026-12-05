import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../expert_hub/expert_landing_chip_menu.dart';
import '../../team_hub/team_landing_chip_menu.dart';

/// Leaf selection coming from the landing expert submenu.
@immutable
class LandingExpertPick {
  const LandingExpertPick(this.value);

  final Object? value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LandingExpertPick && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Leaf selection coming from the landing team submenu.
@immutable
class LandingTeamPick {
  const LandingTeamPick(this.value);

  final Object? value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LandingTeamPick && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Builds the "专家" submenu that lives inside the toolbar's more-options menu.
List<TpActionMenuSpec> buildLandingExpertSubmenuSpecs({
  required String label,
  required String noneSelectedLabel,
  required String browseAllLabel,
  required String? selectedExpertKey,
  required List<({String key, String name})> recentExperts,
}) {
  final children = buildExpertLandingChipMenuSpecs(
    noneSelectedLabel: noneSelectedLabel,
    browseAllLabel: browseAllLabel,
    selectedExpertKey: selectedExpertKey,
    recentExperts: recentExperts,
  );
  return [
    TpActionMenuSpec.submenu(
      label: label,
      icon: Icons.psychology_outlined,
      children: [for (final spec in children) _wrapExpertSpec(spec)],
    ),
  ];
}

/// Builds the "团队" submenu that lives inside the toolbar's more-options menu.
List<TpActionMenuSpec> buildLandingTeamSubmenuSpecs({
  required String label,
  required String browseAllLabel,
  String? generateLaunchLabel,
  required String? selectedTeamId,
  bool generateLaunchSelected = false,
  required List<({String id, String name})> recentTeams,
}) {
  final children = buildTeamLandingChipMenuSpecs(
    browseAllLabel: browseAllLabel,
    generateLaunchLabel: generateLaunchLabel,
    selectedTeamId: selectedTeamId,
    generateLaunchSelected: generateLaunchSelected,
    recentTeams: recentTeams,
  );
  return [
    TpActionMenuSpec.submenu(
      label: label,
      icon: Icons.groups_outlined,
      children: [for (final spec in children) _wrapTeamSpec(spec)],
    ),
  ];
}

TpActionMenuSpec _wrapExpertSpec(TpActionMenuSpec spec) {
  if (spec.isDivider) return spec;
  return TpActionMenuSpec.item(
    value: LandingExpertPick(spec.value),
    icon: spec.icon,
    iconWidget: spec.iconWidget,
    label: spec.label!,
    subtitle: spec.subtitle,
    subtitleSuffix: spec.subtitleSuffix,
    trailing: spec.trailing,
    enabled: spec.enabled,
    selected: spec.selected,
    tooltip: spec.tooltip,
    tooltipPlacement: spec.tooltipPlacement,
  );
}

TpActionMenuSpec _wrapTeamSpec(TpActionMenuSpec spec) {
  if (spec.isDivider) return spec;
  return TpActionMenuSpec.item(
    value: LandingTeamPick(spec.value),
    icon: spec.icon,
    iconWidget: spec.iconWidget,
    label: spec.label!,
    subtitle: spec.subtitle,
    subtitleSuffix: spec.subtitleSuffix,
    trailing: spec.trailing,
    enabled: spec.enabled,
    selected: spec.selected,
    tooltip: spec.tooltip,
    tooltipPlacement: spec.tooltipPlacement,
  );
}

/// Which identity tag the landing toolbar should show.
enum LandingSelectionTagKind { none, expert, team, generate }

/// Resolves the landing toolbar tag from the current selection state.
///
/// Precedence: simple+expert → expert; team+generate → generate; team → team.
/// Team-with-no-name still returns [team] so the tag remains the exit affordance.
LandingSelectionTagKind resolveLandingSelectionTagKind({
  required bool isSimple,
  required bool generateLaunch,
  required String? expertKey,
}) {
  if (isSimple) {
    final key = expertKey?.trim() ?? '';
    return key.isEmpty
        ? LandingSelectionTagKind.none
        : LandingSelectionTagKind.expert;
  }
  return generateLaunch
      ? LandingSelectionTagKind.generate
      : LandingSelectionTagKind.team;
}

/// Resolved label for the landing toolbar tag, given the kind and candidates.
String resolveLandingSelectionTagLabel({
  required LandingSelectionTagKind kind,
  required String expertLabel,
  required String? teamName,
  required String selectTeamLabel,
  required String generateLabel,
}) {
  switch (kind) {
    case LandingSelectionTagKind.none:
      return '';
    case LandingSelectionTagKind.expert:
      return expertLabel;
    case LandingSelectionTagKind.generate:
      return generateLabel;
    case LandingSelectionTagKind.team:
      final name = teamName?.trim() ?? '';
      return name.isEmpty ? selectTeamLabel : name;
  }
}

/// True when clearing the tag must clear the expert (simple mode) instead of
/// the team.
bool landingSelectionTagClearsExpert(LandingSelectionTagKind kind) =>
    kind == LandingSelectionTagKind.expert;
