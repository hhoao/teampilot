import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../cubits/expert_hub_cubit.dart';
import '../../cubits/launch_profile_cubit.dart';
import '../../services/launch_profile/team/launch_profile_selectors.dart';
import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../widgets/home_storage_scope.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../services/expert_hub/expert_member_resolver.dart';
import '../../utils/debounce/debounce.dart';
import '../../widgets/cli/member_agent_preset_field.dart';
import '../../widgets/team/team_lead_badge.dart';
import '../expert_hub/expert_landing_picker_sheet.dart';
import '../home_workspace/home_workspace_lazy_mount.dart';
import 'team_config_helpers.dart';
import 'team_config_member_dialogs.dart';
import 'team_config_persist_constants.dart';
import 'team_member_launch_config_section.dart';

class TeamMemberDetailSection extends StatelessWidget {
  const TeamMemberDetailSection({
    super.key,
    required this.teamId,
    required this.selectedMemberId,
  });

  final String teamId;
  final String? selectedMemberId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final textBase = cs.onSurface;
    final memberId = selectedMemberId;
    final hasMember =
        memberId != null &&
        context.select<LaunchProfileCubit, bool>(
          (c) =>
              LaunchProfileSelectors.memberById(
                LaunchProfileSelectors.teamById(c.state, teamId),
                memberId,
              ) !=
              null,
        );
    if (!hasMember) {
      return Center(
        child: Text(
          l10n.openMember,
          textAlign: TextAlign.center,
          style: TpTextStyles.of(
            context,
          ).mdColored(textBase.withValues(alpha: 0.55)),
        ),
      );
    }

    return HomeWorkspaceLazyMount(
      mountKey: '$teamId-$memberId',
      child: SingleChildScrollView(
        child: TeamMemberConfigForm(
          key: ValueKey('member-form-$memberId'),
          teamId: teamId,
          memberId: memberId,
        ),
      ),
    );
  }
}

class TeamMemberConfigForm extends StatefulWidget {
  const TeamMemberConfigForm({
    super.key,
    required this.teamId,
    required this.memberId,
  });

  final String teamId;
  final String memberId;

  @override
  State<TeamMemberConfigForm> createState() => TeamMemberConfigFormState();
}

class TeamMemberConfigFormState extends State<TeamMemberConfigForm> {
  late TextEditingController _agentCtl;
  late TextEditingController _argsCtl;
  late FocusNode _argsFocus;
  late Debouncer _persistDebouncer;
  List<String> _userAgentIds = const [];
  LaunchProfileCubit? _profileCubit;
  bool _controllersSynced = false;
  AgentId? _userAgentsCli;

  LaunchProfileCubit get _cubit {
    final cached = _profileCubit;
    if (cached != null) return cached;
    return context.read<LaunchProfileCubit>();
  }

  TeamMemberConfig? _memberSnapshot(LaunchProfileCubit cubit, String memberId) {
    final team = LaunchProfileSelectors.teamById(cubit.state, widget.teamId);
    return LaunchProfileSelectors.memberById(team, memberId);
  }

  TeamRosterSlot? _slotSnapshot(LaunchProfileCubit cubit, String memberId) {
    final team = LaunchProfileSelectors.teamById(cubit.state, widget.teamId);
    if (team == null) return null;
    for (final slot in team.roster) {
      if (slot.id == memberId) return slot;
    }
    return null;
  }

  TeamMemberConfig? get _member => _memberSnapshot(_cubit, widget.memberId);

  TeamProfile? get _team =>
      LaunchProfileSelectors.teamById(_cubit.state, widget.teamId);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _profileCubit = context.read<LaunchProfileCubit>();
    if (!_controllersSynced) {
      _controllersSynced = true;
      _syncControllersFromMember(
        _memberSnapshot(_profileCubit!, widget.memberId),
      );
    }
    final team = _team;
    final member = _member;
    final cli = team == null || member == null
        ? null
        : memberAgentPresetCli(team: team, member: member);
    if (cli != _userAgentsCli) {
      _userAgentsCli = cli;
      _loadUserAgents();
    }
  }

  @override
  void initState() {
    super.initState();
    _initControllersForMember(null);
    _initFocusNodes();
    _initDebouncer();
  }

  void _initControllersForMember(TeamMemberConfig? member) {
    _agentCtl = TextEditingController(text: member?.agent ?? '');
    _argsCtl = TextEditingController(text: member?.extraArgs ?? '');
  }

  void _initFocusNodes() {
    _argsFocus = FocusNode()..addListener(_onArgsFocusChanged);
  }

  void _initDebouncer() {
    _persistDebouncer = Debouncer(
      tag: 'team_member_config_${widget.teamId}_${widget.memberId}',
      duration: kTeamConfigTextPersistDebounce,
    );
  }

  @override
  void didUpdateWidget(covariant TeamMemberConfigForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.memberId != oldWidget.memberId) {
      _flushPersistForMember(oldWidget.memberId);
      _persistDebouncer.dispose();
      _initDebouncer();
      _syncControllersFromMember(_member);
      return;
    }
    final member = _member;
    if (member == null) return;
    _syncControllerIfIdle(_agentCtl, null, member.agent);
    _syncControllerIfIdle(_argsCtl, _argsFocus, member.extraArgs);
  }

  Future<void> _loadUserAgents() async {
    final team = _team;
    final member = _member;
    if (team == null || member == null) return;
    final cli = memberAgentPresetCli(team: team, member: member);
    if (cli == null) return;
    final registry = AgentCatalogScope.of(context);
    final capability = registry.memberAgentPreset(cli);
    if (capability == null) {
      if (mounted && _userAgentIds.isNotEmpty) {
        setState(() => _userAgentIds = const []);
      }
      return;
    }
    final ids = await capability.loadUserAgentIds(
      storage: homeStorageOf(context),
      environment: registry.hostEnvironment,
    );
    if (!mounted || _userAgentsCli != cli) return;
    setState(() => _userAgentIds = ids);
  }

  void _syncControllersFromMember(TeamMemberConfig? member) {
    if (member == null) return;
    _agentCtl.text = member.agent;
    _argsCtl.text = member.extraArgs;
  }

  void _syncControllerIfIdle(
    TextEditingController controller,
    FocusNode? focus,
    String value,
  ) {
    if (focus != null && focus.hasFocus) return;
    if (controller.text == value) return;
    controller.text = value;
  }

  @override
  void dispose() {
    _flushPersistOnDispose(widget.memberId);
    _persistDebouncer.dispose();
    _argsFocus.dispose();
    _agentCtl.dispose();
    _argsCtl.dispose();
    super.dispose();
  }

  TeamMemberConfig _memberFromControllers(TeamMemberConfig base) {
    return base.copyWith(agent: _agentCtl.text, extraArgs: _argsCtl.text);
  }

  void _flushPersistForMember(String memberId) {
    if (!mounted) return;
    _flushPersistWithCubit(_cubit, memberId);
  }

  void _flushPersistOnDispose(String memberId) {
    final cubit = _profileCubit;
    if (cubit == null) return;
    _flushPersistWithCubit(cubit, memberId);
  }

  void _flushPersistWithCubit(LaunchProfileCubit cubit, String memberId) {
    _persistDebouncer.cancel();
    final member = _memberSnapshot(cubit, memberId);
    if (member == null) return;
    final next = _memberFromControllers(member);
    if (_membersEqualForPersist(member, next)) return;
    unawaited(cubit.updateMember(memberId, next));
  }

  bool _membersEqualForPersist(TeamMemberConfig a, TeamMemberConfig b) {
    return a.agent == b.agent && a.extraArgs == b.extraArgs;
  }

  void _persistImmediate(TeamMemberConfig next) {
    _persistDebouncer.cancel();
    unawaited(_cubit.updateMember(next.id, next));
  }

  void _schedulePersist() {
    _persistDebouncer(() {
      if (!mounted) return;
      final member = _member;
      if (member == null) return;
      final next = _memberFromControllers(member);
      if (_membersEqualForPersist(member, next)) return;
      unawaited(_cubit.updateMember(member.id, next));
    });
  }

  void _onArgsFocusChanged() => _onFieldFocusChanged(_argsFocus);

  void _onFieldFocusChanged(FocusNode node) {
    if (!node.hasFocus) _flushPersistForMember(widget.memberId);
  }

  Future<void> _applyExpert(DiscoverableMember expert) async {
    await _cubit.setMemberExpert(widget.memberId, expert.key);
  }

  Future<void> _openExpertHubPicker() async {
    await showExpertApplyPickerSheet(
      context,
      onApply: (expert) => unawaited(_applyExpert(expert)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final muted = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.55);
    final teamShell = context.select<LaunchProfileCubit, TeamMemberFormShell?>(
      (c) => LaunchProfileSelectors.memberFormShell(
        LaunchProfileSelectors.teamById(c.state, widget.teamId),
      ),
    );
    final discrete = context.select<LaunchProfileCubit, MemberDiscreteFields?>(
      (c) => LaunchProfileSelectors.memberDiscreteFields(
        c.state,
        widget.teamId,
        widget.memberId,
      ),
    );
    // Keep Provider lookups outside select callbacks (nested read/watch is forbidden).
    final expertKey = context.select<LaunchProfileCubit, String?>((c) {
      return _slotSnapshot(c, widget.memberId)?.expertKey;
    });
    final hubState = context.watch<ExpertHubCubit>().state;
    final resolvedExpert = ExpertMemberResolver.resolve(
      key: expertKey,
      hubState: hubState,
    );
    final expertLabel = ExpertMemberResolver.labelForKey(
      key: expertKey,
      fallbackLabel: l10n.expert.hubNoneSelected,
      hubState: hubState,
    );
    final team = _team;
    final member = _member;
    if (team == null ||
        teamShell == null ||
        discrete == null ||
        member == null) {
      return const SizedBox.shrink();
    }
    // Persona prose lives on the catalog expert; prefer live resolve so a
    // stale/empty materialized member cache cannot blank the read-only fields.
    final hasExpert = (expertKey?.trim().isNotEmpty ?? false);
    final responsibilities =
        resolvedExpert?.member.responsibilities.trim().isNotEmpty == true
        ? resolvedExpert!.member.responsibilities
        : member.responsibilities;
    final playbook = resolvedExpert?.member.playbook.trim().isNotEmpty == true
        ? resolvedExpert!.member.playbook
        : member.playbook;
    final emptyPersonaHint = hasExpert
        ? null
        : l10n.member.personaEmptyNoExpert;

    final showMemberAgentPreset = memberShowsAgentPresetUi(
      context,
      team: team,
      member: member,
    );
    final agentPresetCli = memberAgentPresetCli(team: team, member: member);
    if (agentPresetCli != _userAgentsCli) {
      _userAgentsCli = agentPresetCli;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadUserAgents());
      });
    }
    final memberAgentPreset = showMemberAgentPreset && agentPresetCli != null
        ? AgentCatalogScope.of(context).memberAgentPreset(agentPresetCli)
        : null;

    final canDelete = teamShell.memberCount > 1 && !discrete.isTeamLead;
    final errorColor = Theme.of(context).colorScheme.error;

    return TpCard.outlined(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpPreferenceStack(
            title: l10n.member.name,
            subtitle: l10n.member.nameSubtitle,
            titleTrailing: discrete.isTeamLead || canDelete
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (discrete.isTeamLead) const TeamLeadBadge(),
                      if (canDelete)
                        IconButton(
                          tooltip: l10n.delete.delete,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          onPressed: throttledAsync(
                            'team_delete_member_${member.id}',
                            () => confirmDeleteTeamMember(
                              context,
                              _cubit,
                              member,
                              l10n,
                            ),
                          ),
                          icon: Icon(
                            Icons.delete_outline,
                            size: context.tpIconSizes.md,
                            color: errorColor,
                          ),
                        ),
                    ],
                  )
                : null,
            body: Text(
              member.name.trim().isEmpty ? l10n.member.name : member.name,
              style: styles.md,
            ),
            showDividerBelow: true,
          ),
          TpPreferenceStack(
            title: l10n.expert.hubNav,
            subtitle: l10n.expert.hubSubtitle,
            body: Row(
              children: [
                Expanded(child: Text(expertLabel, style: styles.md)),
                OutlinedButton(
                  onPressed: _openExpertHubPicker,
                  child: Text(l10n.expert.hubBrowseAll),
                ),
              ],
            ),
            showDividerBelow: true,
          ),
          MemberLaunchConfigRow(
            teamId: widget.teamId,
            memberId: widget.memberId,
            showDividerBelow: true,
          ),
          TpPreferenceStack(
            title: l10n.member.responsibilities,
            subtitle: l10n.member.promptSubtitle,
            body: _ReadOnlyMultilineText(
              text: responsibilities,
              emptyHint: emptyPersonaHint ?? l10n.member.responsibilitiesEmpty,
              style: styles.md,
              mutedStyle: styles.mdColored(muted),
            ),
            showDividerBelow: true,
          ),
          TpPreferenceStack(
            title: l10n.member.playbook,
            subtitle: l10n.member.playbookSubtitle,
            body: _ReadOnlyMultilineText(
              text: playbook,
              emptyHint: emptyPersonaHint ?? l10n.member.playbookEmpty,
              style: styles.md,
              mutedStyle: styles.mdColored(muted),
            ),
            showDividerBelow: true,
          ),
          TpDisclosure(
            title: l10n.workspace.advancedSettings,
            subtitle: l10n.workspace.advancedSettingsSubtitle,
            children: [
              if (memberAgentPreset != null && agentPresetCli != null)
                TpPreferenceStack(
                  title: l10n.agent.agent,
                  subtitle: memberAgentPresetSubtitle(l10n, memberAgentPreset),
                  body: MemberAgentPresetField(
                    cli: agentPresetCli,
                    agent: member.agent,
                    userAgentIds: _userAgentIds,
                    customAgentController: _agentCtl,
                    fieldKeyPrefix: 'member-${widget.memberId}',
                    onAgentChanged: (value) {
                      _agentCtl.text = value;
                      _persistImmediate(member.copyWith(agent: value));
                    },
                  ),
                  showDividerBelow: true,
                ),
              TpPreferenceStack(
                title: l10n.member.extraArgs,
                subtitle: l10n.member.extraArgsSubtitle,
                body: TextField(
                  controller: _argsCtl,
                  focusNode: _argsFocus,
                  decoration: const InputDecoration(),
                  onChanged: (_) => _schedulePersist(),
                ),
                showDividerBelow: false,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReadOnlyMultilineText extends StatelessWidget {
  const _ReadOnlyMultilineText({
    required this.text,
    required this.emptyHint,
    required this.style,
    required this.mutedStyle,
  });

  final String text;
  final String emptyHint;
  final TextStyle style;
  final TextStyle mutedStyle;

  @override
  Widget build(BuildContext context) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return Text(emptyHint, style: mutedStyle);
    }
    return SelectableText(trimmed, style: style);
  }
}
