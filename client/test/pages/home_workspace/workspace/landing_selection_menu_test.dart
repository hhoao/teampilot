import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/expert_hub/expert_landing_chip_menu.dart';
import 'package:teampilot/pages/home_workspace/workspace/landing_selection_menu.dart';
import 'package:teampilot/pages/team_hub/team_landing_chip_menu.dart';

void main() {
  test('expert submenu wraps every pick value', () {
    final specs = buildLandingExpertSubmenuSpecs(
      label: 'Expert',
      noneSelectedLabel: 'No expert',
      browseAllLabel: 'Browse all experts',
      selectedExpertKey: 'reviewer',
      recentExperts: const [(key: 'reviewer', name: 'Reviewer')],
    );

    expect(specs.single.label, 'Expert');
    final children = specs.single.children!;
    expect(
      children.first.value,
      const LandingExpertPick(ExpertLandingChipAction.clear),
    );
    expect(children[1].value, const LandingExpertPick('reviewer'));
    expect(
      children.last.value,
      const LandingExpertPick(ExpertLandingChipAction.browseAll),
    );
  });

  test('team submenu wraps every pick value', () {
    final specs = buildLandingTeamSubmenuSpecs(
      label: 'Team',
      browseAllLabel: 'Browse all teams',
      generateLaunchLabel: 'Generate and launch',
      selectedTeamId: 'team-1',
      recentTeams: const [(id: 'team-1', name: 'Team One')],
    );

    expect(specs.single.label, 'Team');
    final children = specs.single.children!;
    expect(children.first.value, const LandingTeamPick('team-1'));
    expect(
      children.where(
        (c) =>
            c.value ==
            const LandingTeamPick(TeamLandingChipAction.generateLaunch),
      ),
      hasLength(1),
    );
    expect(
      children.last.value,
      const LandingTeamPick(TeamLandingChipAction.browseAll),
    );
  });
}
