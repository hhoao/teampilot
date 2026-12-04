import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/pages/home_workspace/workspace/landing_auto_worktree.dart';

void main() {
  test('auto-create spec is first and selected only when armed', () {
    final specs = landingAutoWorktreeMenuSpecs(
      armed: true,
      autoCreateLabel: '自动创建工作树',
      worktreeSpecs: [
        TpActionMenuSpec.item(
          value: '/repo',
          icon: Icons.account_tree_outlined,
          label: 'main',
          selected: true,
        ),
      ],
    );
    expect(specs.first.value, kLandingAutoCreateWorktree);
    expect(specs.first.label, '自动创建工作树');
    expect(specs.first.selected, isTrue);
    expect(specs[1].selected, isFalse);
  });

  test(
    'unarmed menu still leads with the item and leaves the path selected',
    () {
      final specs = landingAutoWorktreeMenuSpecs(
        armed: false,
        autoCreateLabel: '自动创建工作树',
        worktreeSpecs: [
          TpActionMenuSpec.item(
            value: '/repo',
            icon: Icons.account_tree_outlined,
            label: 'main',
            selected: true,
          ),
        ],
      );
      expect(specs.first.selected, isFalse);
      expect(specs[1].selected, isTrue);
    },
  );
}
