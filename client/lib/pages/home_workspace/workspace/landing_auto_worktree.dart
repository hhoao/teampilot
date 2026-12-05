import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

const String kLandingAutoCreateWorktree = 'landing-auto-create-worktree';

List<TpActionMenuSpec> landingAutoWorktreeMenuSpecs({
  required bool armed,
  required String autoCreateLabel,
  required List<TpActionMenuSpec> worktreeSpecs,
}) {
  return [
    TpActionMenuSpec.item(
      value: kLandingAutoCreateWorktree,
      icon: Icons.account_tree_outlined,
      label: autoCreateLabel,
      selected: armed,
    ),
    for (final spec in worktreeSpecs)
      spec.isDivider
          ? spec
          : TpActionMenuSpec.item(
              value: spec.value,
              icon: spec.icon,
              label: spec.label ?? '',
              selected: armed ? false : spec.selected,
            ),
  ];
}
