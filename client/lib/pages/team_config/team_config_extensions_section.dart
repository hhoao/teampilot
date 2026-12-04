import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/extension_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'team_config_cards.dart';
import '../../theme/workspace_surface_layers.dart';

enum ExtensionOverrideChoice { followGlobal, forceOn, forceOff }

class TeamExtensionsSection extends StatefulWidget {
  const TeamExtensionsSection({super.key, required this.team});

  final TeamProfile team;

  @override
  State<TeamExtensionsSection> createState() => TeamExtensionsSectionState();
}

class TeamExtensionsSectionState extends State<TeamExtensionsSection> {
  Map<String, bool> _overrides = const {};

  @override
  void initState() {
    super.initState();
    _loadOverrides();
  }

  @override
  void didUpdateWidget(covariant TeamExtensionsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.team.id != widget.team.id) _loadOverrides();
  }

  Future<void> _loadOverrides() async {
    final map = await context.read<ExtensionCubit>().teamOverrides(
      widget.team.id,
    );
    if (!mounted) return;
    setState(() => _overrides = map);
  }

  ExtensionOverrideChoice _choiceFor(String id) {
    if (!_overrides.containsKey(id)) {
      return ExtensionOverrideChoice.followGlobal;
    }
    return _overrides[id]!
        ? ExtensionOverrideChoice.forceOn
        : ExtensionOverrideChoice.forceOff;
  }

  bool _effective(ExtensionRow row) {
    final override = _overrides[row.id];
    return override ?? row.globalEnabled;
  }

  Future<void> _setChoice(String id, ExtensionOverrideChoice choice) async {
    final value = switch (choice) {
      ExtensionOverrideChoice.followGlobal => null,
      ExtensionOverrideChoice.forceOn => true,
      ExtensionOverrideChoice.forceOff => false,
    };
    await context.read<ExtensionCubit>().setTeamOverride(
      widget.team.id,
      id,
      value,
    );
    await _loadOverrides();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final rows = context.watch<ExtensionCubit>().state.rows;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TeamConfigCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TeamConfigCardHeader(title: l10n.team.extensionsTitle),
                const SizedBox(height: 6),
                Text(
                  l10n.team.extensionsSubtitle,
                  style: TpTextStyles.of(context).smColored(
                    Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(height: 14),
                for (final row in rows)
                  TeamExtensionRow(
                    row: row,
                    choice: _choiceFor(row.id),
                    effective: _effective(row),
                    onChoice: (c) => _setChoice(row.id, c),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class TeamExtensionRow extends StatelessWidget {
  const TeamExtensionRow({
    super.key,
    required this.row,
    required this.choice,
    required this.effective,
    required this.onChoice,
    this.effectiveOnLabel,
    this.effectiveOffLabel,
  });

  final ExtensionRow row;
  final ExtensionOverrideChoice choice;
  final bool effective;
  final ValueChanged<ExtensionOverrideChoice> onChoice;
  final String? effectiveOnLabel;
  final String? effectiveOffLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: workspaceInsetDecoration(cs, radius: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(row.name, style: TpTextStyles.of(context).mdBold),
                  Text(
                    effective
                        ? (effectiveOnLabel ?? l10n.team.extensionEffectiveOn)
                        : (effectiveOffLabel ??
                              l10n.team.extensionEffectiveOff),
                    style: TpTextStyles.of(
                      context,
                    ).smColored(cs.onSurface.withValues(alpha: 0.6)),
                  ),
                ],
              ),
            ),
            Flexible(
              fit: FlexFit.loose,
              child: TpCompactSelect<ExtensionOverrideChoice>(
                value: choice,
                onChanged: (c) {
                  if (c != null) onChoice(c);
                },
                entries: [
                  (
                    ExtensionOverrideChoice.followGlobal,
                    l10n.team.extensionFollowGlobal,
                  ),
                  (ExtensionOverrideChoice.forceOn, l10n.team.extensionForceOn),
                  (
                    ExtensionOverrideChoice.forceOff,
                    l10n.team.extensionForceOff,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
