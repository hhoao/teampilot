import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../cubits/launch_profile_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/team_config.dart';
import '../../services/app/platform_utils.dart';
import '../../utils/ui/app_keys.dart';
import '../../utils/debounce/debounce.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../widgets/settings/workspace_hub_shell.dart';
import '../../widgets/settings/workspace_section_host.dart';
import 'team_config_extensions_section.dart';
import 'team_config_hooks_section.dart';
import 'team_config_info_section.dart';
import 'team_config_mcp_section.dart';
import 'team_config_member_dialogs.dart';
import 'team_config_member_section.dart';
import 'team_config_nav_panel.dart';
import 'team_config_plugins_section.dart';
import 'team_config_section.dart';
import 'team_config_skills_section.dart';

export 'team_config_section.dart';

/// Android hub: team settings sections as a list (each opens a full page).
class TeamConfigHubPage extends StatelessWidget {
  const TeamConfigHubPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final teamCubit = context.watch<LaunchProfileCubit>();
    final team = teamCubit.state.selectedTeam;

    if (team == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final entries = <WorkspaceHubEntry>[
      WorkspaceHubEntry(
        title: l10n.team.settings,
        icon: Icons.groups_outlined,
        onTap: throttledTap(
          'team_config_hub_team',
          () => context.push('/team-config/team'),
        ),
      ),
      WorkspaceHubEntry(
        title: l10n.team.skillsNav,
        icon: Icons.extension_outlined,
        onTap: throttledTap(
          'team_config_hub_skills',
          () => context.push('/team-config/skills'),
        ),
      ),
      WorkspaceHubEntry(
        title: l10n.team.pluginsNav,
        icon: Icons.widgets_outlined,
        onTap: throttledTap(
          'team_config_hub_plugins',
          () => context.push('/team-config/plugins'),
        ),
      ),
      WorkspaceHubEntry(
        title: l10n.team.mcpNav,
        icon: Icons.hub_outlined,
        onTap: throttledTap(
          'team_config_hub_mcp',
          () => context.push('/team-config/mcp'),
        ),
      ),
      WorkspaceHubEntry(
        title: l10n.team.extensionsNav,
        icon: Icons.power_outlined,
        onTap: throttledTap(
          'team_config_hub_extensions',
          () => context.push('/team-config/extensions'),
        ),
      ),
      WorkspaceHubEntry(
        title: l10n.team.hooksNav,
        icon: Icons.bolt_outlined,
        onTap: throttledTap(
          'team_config_hub_hooks',
          () => context.push('/team-config/hooks'),
        ),
      ),
      for (final member in team.members)
        WorkspaceHubEntry(
          title: member.name.trim().isEmpty ? l10n.member.name : member.name,
          showLeaderBadge: TeamMemberNaming.isTeamLead(member),
          icon: Icons.person_outline,
          onTap: throttledTap(
            'team_config_hub_member_${member.id}',
            () => context.push('/team-config/members/${member.id}'),
          ),
        ),
      WorkspaceHubEntry(
        title: '${l10n.add} ${l10n.member.name}',
        icon: Icons.person_add_outlined,
        onTap: throttledAsync('team_config_hub_add_member', () async {
          final addedId = await pickAndAddTeamMemberFromExpertHub(
            context,
            teamCubit,
          );
          if (!context.mounted || addedId == null) return;
          context.push('/team-config/members/$addedId');
        }),
      ),
    ];

    return WorkspaceHubPage(
      pageKey: AppKeys.teamConfigHub,
      title: l10n.team.config,
      subtitle: l10n.team.settingsSubtitle,
      entries: entries,
    );
  }
}

class TeamConfigPage extends StatelessWidget {
  const TeamConfigPage({required this.section, this.memberId, super.key});

  final TeamConfigSection section;
  final String? memberId;

  String? _memberRouteId(TeamProfile team, {String? preferred}) {
    if (team.members.isEmpty) return null;
    final sid = preferred;
    if (sid != null && team.members.any((m) => m.id == sid)) return sid;
    return team.members.first.id;
  }

  String? _effectiveMemberId(TeamProfile team) {
    if (section != TeamConfigSection.members) return null;
    return _memberRouteId(team, preferred: memberId);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final teamCubit = context.watch<LaunchProfileCubit>();
    final team = teamCubit.state.selectedTeam;

    if (team == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final resolvedMemberId = _effectiveMemberId(team);
    final body = switch (section) {
      TeamConfigSection.team => TeamInfoSection(team: team, cubit: teamCubit),
      TeamConfigSection.skills => TeamSkillsSection(
        team: team,
        cubit: teamCubit,
      ),
      TeamConfigSection.plugins => TeamPluginsSection(
        team: team,
        cubit: teamCubit,
      ),
      TeamConfigSection.mcp => TeamMcpSection(team: team, cubit: teamCubit),
      TeamConfigSection.extensions => TeamExtensionsSection(team: team),
      TeamConfigSection.hooks => TeamHooksSection(
        assignedIds: team.hookIds,
        onAssignedChanged: (ids) =>
            teamCubit.updateSelected(team.copyWith(hookIds: ids)),
      ),
      TeamConfigSection.members => TeamMemberDetailSection(
        teamId: team.id,
        selectedMemberId: resolvedMemberId,
      ),
    };

    return WorkspaceAdaptiveSectionPage(
      pageKey: AppKeys.teamConfigWorkspace,
      title: l10n.team.config,
      subtitle: l10n.team.settingsSubtitle,
      showSubtitle: false,
      nav: TeamConfigNavPanel(
        team: team,
        section: section,
        selectedMemberId: resolvedMemberId,
        onSelect: (s) {
          if (s == TeamConfigSection.members) {
            final id = _memberRouteId(team, preferred: memberId);
            if (id != null) {
              navigateWorkspaceRoute(
                context,
                memberRoutePath('/team-config', id),
              );
            }
            return;
          }
          navigateWorkspaceRoute(context, s.routePath('/team-config'));
        },
        onSelectMember: (id) => navigateWorkspaceRoute(
          context,
          memberRoutePath('/team-config', id),
        ),
        onAddMember: () async {
          final addedId = await pickAndAddTeamMemberFromExpertHub(
            context,
            teamCubit,
          );
          if (!context.mounted || addedId == null) return;
          navigateWorkspaceRoute(
            context,
            memberRoutePath('/team-config', addedId),
          );
        },
        l10n: l10n,
      ),
      body: KeyedSubtree(
        key: ValueKey('${section.name}-${resolvedMemberId ?? ''}'),
        child: body,
      ),
    );
  }
}
