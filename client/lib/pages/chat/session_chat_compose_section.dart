import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/agent_attention_cubit.dart';
import '../../cubits/app_provider_cubit.dart';
import '../../cubits/session/acp/acp_chat_runtime_cubit.dart';
import '../../cubits/chat_cubit.dart';
import '../../services/chat/session/session_connect_request.dart';
import '../../cubits/cli_presets_cubit.dart';
import '../../cubits/expert_hub_cubit.dart';
import '../../cubits/launch_profile_cubit.dart';
import '../../cubits/plugin_cubit.dart';
import '../../cubits/skill_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../models/app_session.dart';
import '../../models/landing_launch_context.dart';
import '../../models/workspace.dart';
import '../../repositories/session_repository.dart';
import '../../services/acp/acp_client_extensions.dart';
import '../../services/acp/acp_model_ref.dart';
import '../../services/cli/preset_resolver.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../services/chat/conversation/compose/compose_at_file_refs.dart';
import '../../widgets/home_storage_scope.dart';
import '../../services/chat/conversation/compose/compose_clip.dart';
import '../../services/chat/conversation/compose/compose_file_attach.dart';
import '../../services/chat/conversation/compose/compose_text_controller.dart';
import '../../services/chat/conversation/compose/compose_file_drop_ingestor.dart';
import '../../services/chat/conversation/compose/compose_landing_bundle.dart';
import '../../services/chat/conversation/compose/compose_slash_catalog.dart';
import '../../services/chat/conversation/compose/compose_voice_input.dart';
import '../../services/expert_hub/builtin_member_templates.dart';
import '../../services/expert_hub/expert_member_resolver.dart';
import '../../services/chat/conversation/follow_up/follow_up_queue.dart';
import '../../services/chat/send/send_transaction.dart';
import '../../services/chat/conversation/history/session_history_pagination.dart';
import '../../services/chat/session/chat_tab.dart';
import '../../services/chat/session/session_member_cli_resolver.dart';
import '../../services/workbench/workbench_editor_opener.dart';
import '../../utils/ui/format_tokens.dart';
import '../../widgets/app_toast/app_toast.dart';
import '../../widgets/cli/cli_brand_icon.dart';
import '../../widgets/compose/compose_chrome.dart';
import '../../widgets/compose/compose_model_preset_chip.dart';
import '../../widgets/compose/context_window_edit_dialog.dart';
import '../../widgets/compose/simple_custom_launch_dialog.dart';
import '../../widgets/compose/workspace_compose_card.dart';
import '../../widgets/follow_up/follow_up_queue_strip.dart';
import '../home_workspace/workspace/acp_compose_permission.dart';
import '../home_workspace/workspace/config/cli_preset_edit_dialog.dart';
import '../home_workspace/workspace/config/cli_preset_provider_navigation.dart';
import '../home_workspace/workspace/config/cli_presets_manage_dialog.dart';
import '../home_workspace/workspace/workspace_landing_team_settings_dialog.dart';
import 'acp_ask_card.dart';
import 'acp_permission_card.dart';
import 'acp_plan_card.dart';
import 'acp_runtime_scope.dart';
import 'agent_permission_attention_banner.dart';
import '../../services/session_sync/session_protocol_controller.dart';
import '../../services/acp/acp_session.dart';
import 'compose_stop_visibility.dart';
import 'session_seat_working.dart';
import 'history_continue_delivery.dart';
import 'history_mailbox_queued_strip.dart';
import 'session_model_menu.dart';
import 'session_mode_menu.dart';
import 'session_config_menu.dart';
import 'session_chat_voice_controller.dart';
import 'session_launch_error_banner.dart';
import 'session_launch_error_visibility.dart';
import 'session_launch_failure_presenter.dart';

/// Self-contained compose section that reads its own cubits via
/// [context.select], eliminating the need for the parent to pass computed
/// values.
class SessionChatComposeSection extends StatelessWidget {
  const SessionChatComposeSection({
    required this.session,
    required this.workspace,
    required this.selectedMemberId,
    required this.shellMemberId,
    required this.composeController,
    required this.composeFocusNode,
    this.composeClip,
    required this.voiceController,
    required this.isSubmitting,
    required this.workspaceRoot,
    required this.workspaceBundle,
    required this.launchError,
    required this.onRemapDeadTarget,
    required this.onRetry,
    required this.sessionConnectInProgress,
    required this.mailboxMails,
    required this.onAttach,
    required this.onPasteImage,
    required this.routeActive,
    required this.onSubmit,
    this.userStoppedTurn = false,
    this.onUserStoppedTurn,
    this.turnStarting = false,
    this.editOperationInFlight = false,
    this.acpRuntime,
    this.remoteBusyMemberId,
    super.key,
  });

  final AppSession session;
  final Workspace workspace;
  final String selectedMemberId;
  final String shellMemberId;
  final ComposeTextController composeController;
  final FocusNode composeFocusNode;

  /// Optional paste-collapse buffer. The visible controller holds only the
  /// follow-up text while collapsed; canSubmit and the submitted message
  /// account for the block.
  final ComposeClip? composeClip;
  final SessionVoiceController voiceController;
  final bool isSubmitting;
  final String workspaceRoot;
  final ConfigBundle workspaceBundle;
  final String? launchError;
  final VoidCallback? onRemapDeadTarget;
  final VoidCallback? onRetry;
  final bool sessionConnectInProgress;

  /// Accepted mailbox transactions awaiting consumption.
  final List<SendTransaction> mailboxMails;
  final VoidCallback onAttach;
  final Future<bool> Function() onPasteImage;
  final bool routeActive;
  final Future<HistoryContinueSubmitResult> Function(String message) onSubmit;

  /// Compose Stop latch: hide Stop immediately while PTY idleAfter still
  /// reports working (cancel redraw noise).
  final bool userStoppedTurn;
  final VoidCallback? onUserStoppedTurn;

  /// History continue is awaiting connect / boot (Starting tip) — show Stop
  /// even though the seat is not [memberWorking] yet.
  final bool turnStarting;

  /// An edited-message resend is running; Stop cancels that transaction.
  final bool editOperationInFlight;

  /// First busy seat when the desktop authority owns this session. The
  /// compose Stop then routes `turn.cancel` over the session plane.
  final String? remoteBusyMemberId;

  /// The session's terminal-less ACP runtime, when this is an ACP chat
  /// session. Drives the ACP permission card + the compose lock while the
  /// agent holds a permission request.
  final AcpChatRuntimeCubit? acpRuntime;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final spacing = context.tpSpacing;
    final remoteBusy = remoteBusyMemberId?.trim().isNotEmpty ?? false;

    // -- Read cubits via context.select ----------------------------------
    final skills = seatSelect<SkillCubit, List<Skill>>(
      context,
      (c) => c.state.installed,
    );
    final plugins = seatSelect<PluginCubit, List<Plugin>>(
      context,
      (c) => c.state.installed,
    );
    final presets = seatSelect<CliPresetsCubit, List<CliPreset>>(
      context,
      (c) => c.state.presets,
    );
    final liveSession = seatSelect<ChatCubit, AppSession>(
      context,
      (c) => _cubitSession(c, session.sessionId) ?? session,
    );
    final team = _readLiveTeam(context);
    final hubState = _readExpertHubState(context);

    final permissionWaiting = seatSelect<AgentAttentionCubit, bool>(
      context,
      (c) => AgentPermissionAttentionBanner.isSelectedSeatWaiting(
        attention: c,
        session: session,
        selectedMemberId: selectedMemberId,
      ),
    );

    // Terminal-less ACP session: the pending permission card + compose lock
    // live on the ACP runtime's own state (the attention seat is keyed
    // 'acp', which the banner's seat lookup cannot resolve for a simple
    // session).
    final acpUi = AcpRuntimeScope.maybeOf(context);
    final acpPending = acpRuntime == null ? null : acpUi?.pendingClient;
    final acpPermissionWaiting = acpPending != null;
    final acpTurnInFlight = acpRuntime != null && (acpUi?.inTurn ?? false);
    final acpModelState = acpRuntime == null ? null : acpUi?.modelState;
    final acpModeState = acpRuntime == null ? null : acpUi?.modeState;
    final acpConfigOptions = acpRuntime == null
        ? const <AcpConfigOption>[]
        : acpUi?.configOptions ?? const <AcpConfigOption>[];

    final chat = context.read<ChatCubit>();
    watchSessionSeatWorking(
      context,
      workspaceId: session.workspaceId,
      sessionId: session.sessionId,
      memberId: shellMemberId,
    );
    final memberWorking = chat.isMemberWorking(
      session.sessionId,
      shellMemberId,
    );
    final lockedCli = _lockedCli(
      session: session,
      team: team,
      presets: presets,
      selectedMemberId: selectedMemberId,
    );
    final registry = AgentCatalogScope.of(context);
    // The agent's advertised mode list is the single mode control. It lives in
    // the add menu (not a chip) so a long list cannot push the compose row
    // sideways, matching the landing surface.
    final declaredModes =
        registry
            .capability<AcpModeCatalogCapability>(lockedCli)
            ?.declaredModes ??
        const <AcpModeDescriptor>[];
    final acpModeSpecs = acpModeState == null || acpModeState.options.length < 2
        ? null
        : buildSessionModeMenuSpecs(
            modeState: acpModeState,
            label: (option) =>
                acpModeName(l10n, option: option, declared: declaredModes),
            description: (option) => acpModeDescription(
              l10n,
              option: option,
              declared: declaredModes,
            ),
          );
    final currentMode = acpModeState?.currentOption;
    final acpModeLabel = currentMode == null
        ? acpModeState?.currentId
        : acpModeName(l10n, option: currentMode, declared: declaredModes);
    final supportsTurnInterrupt =
        registry
            .capability<TerminalBehaviorCapability>(lockedCli)
            ?.supportsTurnInterrupt ??
        false;
    final skillSyntax = registry.capability<SkillCapability>(lockedCli);
    final agentCommands = acpRuntime == null
        ? const <NativeCommand>[]
        : (acpUi?.availableCommands ?? const <NativeCommand>[]);
    final nativeCommands = selectComposeNativeCommands(
      agentCommands: agentCommands,
      staticCommands:
          registry.capability<NativeCommandCapability>(lockedCli)?.commands ??
          const <NativeCommand>[],
    );

    // -- Derived values --------------------------------------------------
    final sameCliPresets = presetsForCli(presets, lockedCli);
    final selectedPresetId = _selectedPresetId(
      session: session,
      team: team,
      selectedMemberId: selectedMemberId,
    );
    final selectedPreset = selectedPresetId == null
        ? null
        : sameCliPresets.where((p) => p.id == selectedPresetId).firstOrNull;
    final providerList = seatSelect<AppProviderCubit, List<AppProviderConfig>>(
      context,
      (c) => c.state.providersFor(lockedCli),
    );
    final activeProviderId = session.provider.trim().isNotEmpty
        ? session.provider
        : (selectedPreset?.provider ?? '');
    final activeProvider = providerList
        .where((p) => p.id == activeProviderId)
        .firstOrNull;
    final providerCapability = registry.capability<ProviderCapability>(lockedCli);

    /// Muted menu-row label for a per-model context window.
    String? contextWindowLabel(int tokens) =>
        l10n.modelContextWindowShort(tokens: compactTokenCount(tokens));

    /// Live ACP ids may be namespace-qualified (`opencode-go/x`) while the
    /// provider's model rows are keyed by the bare served id.
    int? agentContextWindow(String modelId) {
      final trimmed = modelId.trim();
      final candidates = [
        trimmed,
        if (trimmed.contains('/')) trimmed.split('/').last,
      ];
      for (final id in candidates) {
        final window =
            resolveModelContextWindow(activeProvider, model: id, entryId: id) ??
            providerReportedContextWindow(
              providerCapability,
              providerId: session.provider,
              modelId: id,
            );
        if (window != null) return window;
      }
      return null;
    }

    String? agentContextWindowLabel(String modelId) {
      final window = agentContextWindow(modelId);
      return window == null ? null : contextWindowLabel(window);
    }

    final modelLabel = session.isSimple
        ? simpleLaunchChipLabel(
            presetName: selectedPreset?.name,
            cli: lockedCli,
            provider: session.provider,
            model: providerModelLabel(
              registry.capability<ProviderCapability>(lockedCli),
              providerId: session.provider,
              modelId: session.model,
            ),
            emptyLabel: l10n.workspace.chatLandingUsePreset,
          )
        : (selectedPreset?.name.trim().isNotEmpty == true
              ? selectedPreset!.name.trim()
              : l10n.workspace.chatLandingUsePreset);
    final acpModelLabel = acpModelState == null
        ? null
        : (acpModelState.currentOption?.name ??
              (acpModelState.options.isNotEmpty
                  ? acpModelState.options.first.name
                  : acpModelState.currentId));
    final modelChipLabel = acpModelLabel ?? modelLabel;

    // Standalone effort / context-window selectors next to the model chip.
    var effortModelId = session.model.trim();
    if (providerCapability != null &&
        effortModelId.contains('/') &&
        !providerCapability.isApplicable(model: effortModelId)) {
      effortModelId = effortModelId.split('/').last;
    }
    final availableEfforts =
        session.isSimple &&
            providerCapability != null &&
            effortModelId.isNotEmpty &&
            providerCapability.isApplicable(model: effortModelId)
        ? providerCapability.effortCandidates(
            model: effortModelId,
            provider: activeProvider,
          )
        : const <String>[];

    void handleValue(Object? value) => unawaited(
      _onCascadeSelected(
        context: context,
        session: session,
        team: team,
        sameCliPresets: sameCliPresets,
        lockedCli: lockedCli,
        selectedMemberId: selectedMemberId,
        acpRuntime: acpRuntime,
        value: value,
      ),
    );

    // Agent-declared live options land in the "more options" menu, never as
    // their own toolbar chips: a long agent list would otherwise push the row
    // past the composer. Icons for the package's own categories come from the
    // landing catalog (live options only carry ACP's reserved category).
    final declaredConfigs =
        registry
            .capability<AcpConfigOptionCatalogCapability>(lockedCli)
            ?.declaredConfigOptions(session.provider) ??
        const <AcpConfigOptionDescriptor>[];
    final declaredConfigsById = {
      for (final descriptor in declaredConfigs) descriptor.id: descriptor,
    };
    final configIcons = <String, IconData>{
      for (final descriptor in declaredConfigs)
        if (descriptor.icon != null) descriptor.id: descriptor.icon!,
    };
    final configSubmenus = <TpActionMenuSpec>[
      for (final option in acpConfigOptions)
        if (buildAcpConfigSubmenu(
              option: option,
              label: acpConfigOptionName(
                l10n,
                id: option.id,
                fallback: option.name,
                category: option.category,
                nameKey: declaredConfigsById[option.id]?.nameKey,
              ),
              choiceLabel: (choice) => acpConfigChoiceName(
                l10n,
                id: option.id,
                value: choice.value,
                fallback: choice.name,
                category: option.category,
                nameKey:
                    declaredConfigsById[option.id]?.choiceNameKeys[choice.value],
              ),
              onLabel: l10n.acp.configOn,
              offLabel: l10n.acp.configOff,
              icon:
                  configIcons[option.id] ?? acpConfigOptionIcon(option.category),
            )
            case final submenu?)
          submenu,
    ];
    // The package effort table feeds the CLI's `effortLevel` /
    // `reasoningEffort` config, so it is a real control until the agent
    // advertises its own `thought_level` option.
    final agentOwnsEffort = acpConfigOptions.any(
      (option) => option.category == AcpConfigCategory.thoughtLevel,
    );
    // A context-window override only appears for CLIs that read the provider's
    // per-model `contextWindow` key; the others would silently ignore it.
    final supportsWindow =
        session.isSimple &&
        providerSupportsContextWindowOverride(providerCapability);
    final currentWindow = supportsWindow
        ? resolveModelContextWindow(
            activeProvider,
            model: effortModelId,
            entryId: effortModelId,
          )
        : null;
    final tuningRows = <TpActionMenuSpec>[
      if (acpModeSpecs != null)
        TpActionMenuSpec.submenu(
          label: l10n.acp.modeLabel,
          icon: Icons.shield_outlined,
          trailingSubtitle: acpModeLabel,
          children: acpModeSpecs,
        ),
      if (!agentOwnsEffort &&
          availableEfforts.isNotEmpty &&
          activeProvider != null)
        TpActionMenuSpec.submenu(
          label: l10n.modelEffortLabel,
          icon: Icons.speed_rounded,
          children: buildComposeEffortSpecs(
            cli: lockedCli,
            providerId: activeProvider.id,
            modelId: session.model,
            efforts: availableEfforts,
            selectedEffort: session.effort,
            defaultLabel: l10n.compose.cascadeDefaultEffort,
          ),
        ),
      if (supportsWindow && activeProvider != null && effortModelId.isNotEmpty)
        TpActionMenuSpec.submenu(
          label: l10n.modelContextWindowEdit,
          icon: Icons.data_usage_rounded,
          children: buildComposeContextWindowSpecs(
            cli: lockedCli,
            providerId: activeProvider.id,
            modelId: effortModelId,
            currentWindow: currentWindow,
            defaultLabel: l10n.modelContextWindowDefault,
            customLabel: l10n.modelContextWindowCustom,
            formatTokens: compactTokenCount,
          ),
        ),
      ...configSubmenus,
    ];
    final moreOptions = session.isSimple ||
            configSubmenus.isNotEmpty ||
            acpModeSpecs != null
        ? ComposeMoreOptions(
            menus: tuningRows,
            securityContinuesMenus: tuningRows.isNotEmpty,
            onSelected: (value) {
              if (value is AcpModePick) {
                final runtime = acpRuntime;
                if (runtime != null) {
                  unawaited(
                    _switchAcpMode(
                      context: context,
                      runtime: runtime,
                      value: value,
                    ),
                  );
                }
                return;
              }
              if (value is AcpConfigPick || value is AcpConfigTogglePick) {
                final runtime = acpRuntime;
                if (runtime != null) {
                  unawaited(
                    _switchAcpConfig(
                      context: context,
                      runtime: runtime,
                      value: value,
                    ),
                  );
                }
                return;
              }
              handleValue(value);
            },
          )
        : null;
    final identityLabel = resolveIdentityLabel(
      session: session,
      team: team,
      hubState: hubState,
      expertFallback: l10n.expert.hubNoneSelected,
    );
    final workspaceForSettings = _workspaceForSettings(context);
    final showTeamSettings = !session.isSimple && team != null;
    final liveTeam = team;
    final teamSettingsAttention =
        showTeamSettings &&
        liveTeam != null &&
        landingTeamSettingsNeedsAttention(
          workspace: workspaceForSettings,
          team: liveTeam,
        );

    final followUpSeatKey = _followUpSeatKey(session.sessionId, shellMemberId);

    final dropTarget = _buildDropTarget(
      context,
      workspaceRoot,
      composeController,
    );

    final slashBundle = _slashBundle(
      workspaceRoot: workspaceRoot,
      workspaceBundle: workspaceBundle,
      session: session,
      team: team,
      hubState: hubState,
    );

    final Widget acpPendingCard;
    switch (acpPending) {
      case AcpPendingPermission(:final request):
        acpPendingCard = AcpPermissionCard(
          runtime: acpRuntime!,
          pendingPermission: request,
        );
      case AcpPendingAsk(:final questions):
        acpPendingCard = AcpAskCard(runtime: acpRuntime!, questions: questions);
      case AcpPendingPlan(:final planText):
        acpPendingCard = AcpPlanCard(runtime: acpRuntime!, planText: planText);
      case null:
        acpPendingCard = AgentPermissionAttentionBanner(
          session: session,
          selectedMemberId: selectedMemberId,
        );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final columnWidth = resolveSessionHistoryColumnWidth(
          constraints.maxWidth,
        );
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: columnWidth),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                spacing.md,
                0,
                spacing.md,
                spacing.lg,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  acpPendingCard,
                  StreamBuilder<FollowUpQueue>(
                    stream: chat.followUpQueue.watch(followUpSeatKey),
                    initialData: chat.followUpQueue.queueFor(followUpSeatKey),
                    builder: (context, snapshot) {
                      final queue = snapshot.data ?? const FollowUpQueue();
                      return FollowUpQueueStrip(
                        queue: queue,
                        onDelete: (id) =>
                            chat.followUpQueue.remove(followUpSeatKey, id),
                        onEdit: (id, content) => chat.followUpQueue.edit(
                          followUpSeatKey,
                          id,
                          content,
                        ),
                        onMoveUp: (id) =>
                            chat.followUpQueue.moveUp(followUpSeatKey, id),
                        onResume: () => unawaited(
                          chat.resumeFollowUpQueue(
                            session.sessionId,
                            shellMemberId,
                          ),
                        ),
                      );
                    },
                  ),
                  HistoryMailboxQueuedStrip(
                    mails: mailboxMails,
                    onDismiss: (id) =>
                        chat.dismissSend(session.sessionId, id),
                  ),
                  // Same slot as the old delivery-recovery strip: above the
                  // compose card, not inside it.
                  ..._composeLaunchErrorStrip(context, spacing: spacing),
                  _CascadeCatalogLive(
                    registry: registry,
                    cli: lockedCli,
                    enabled: session.isSimple,
                    builder: (context, catalogLoads) {
                      final cascadeGroups = session.isSimple
                          ? resolveComposeCascadeCliGroups(
                              registry: registry,
                              providersByCli: {
                                lockedCli: providerList.toList(growable: false),
                              },
                              cliItems: [lockedCli],
                              liveModelsByNamespace: acpModelState == null
                                  ? const {}
                                  : acpLiveModelsByNamespace(acpModelState),
                              catalogLoads: catalogLoads,
                            )
                          : const <ComposeCascadeCliGroup>[];
                      final launchSpecs = session.isSimple
                          ? buildComposeModelCascadeMenuSpecs(
                              presets: presetsByRecentUse(sameCliPresets),
                              selectedPresetId: selectedPresetId,
                              emptyHintLabel:
                                  l10n.workspace.cliPresetsEmptyHint,
                              emptyProvidersLabel:
                                  l10n.compose.cascadeNoProviders,
                              presetsLabel: l10n.compose.cascadePresets,
                              defaultEffortLabel:
                                  l10n.compose.cascadeDefaultEffort,
                              customModelIdLabel:
                                  l10n.compose.cascadeCustomModelId,
                              noModelsLabel: l10n.compose.cascadeNoModels,
                              modelsLoadingLabel:
                                  l10n.compose.cascadeModelsLoading,
                              refreshModelsLabel:
                                  l10n.compose.cascadeRefreshModels,
                              savePresetLabel: l10n.compose.cascadeSavePreset,
                              managePresetsLabel:
                                  l10n.workspace.cliAddPresetTitle,
                              providerConfigLabel:
                                  l10n.workspace.cliProviderConfig,
                              cliGroups: cascadeGroups,
                              groupByCli: false,
                              catalogLoads: catalogLoads,
                              modelLabel: (cli, providerId, modelId) =>
                                  providerModelLabel(
                                    registry.capability<ProviderCapability>(
                                      cli,
                                    ),
                                    providerId: providerId,
                                    modelId: modelId,
                                  ),
                              modelTooltip: (cli, providerId, modelId) =>
                                  providerModelDescription(
                                    registry.capability<ProviderCapability>(
                                      cli,
                                    ),
                                    providerId: providerId,
                                    modelId: modelId,
                                  ),
                              modelCreditLabel: (cli, providerId, modelId) =>
                                  providerModelCreditMultiplier(
                                    registry.capability<ProviderCapability>(
                                      cli,
                                    ),
                                    providerId: providerId,
                                    modelId: modelId,
                                  ),
                              contextWindowLabel: contextWindowLabel,
                              reportedContextWindow: (cli, providerId, modelId) =>
                                  providerReportedContextWindow(
                                    registry.capability<ProviderCapability>(cli),
                                    providerId: providerId,
                                    modelId: modelId,
                                  ),
                              showEffortLevels: false,
                              onModelsOpened: (cli, pid, config) =>
                                  refreshComposeCascadeCatalog(
                                    context,
                                    cli: cli,
                                    providerId: pid,
                                    provider: config,
                                  ),
                              onRefreshModels: (cli, pid, config) =>
                                  refreshComposeCascadeCatalog(
                                    context,
                                    cli: cli,
                                    providerId: pid,
                                    provider: config,
                                    forceRefresh: true,
                                  ),
                            )
                          : teamPresetMenuSpecs(
                              context: context,
                              presets: sameCliPresets,
                              selectedPresetId: selectedPresetId,
                              emptyHintLabel:
                                  l10n.workspace.cliPresetsEmptyHint,
                            );
                      final cascadeSpecs = acpModelState == null
                          ? launchSpecs
                          : buildSessionModelMenuSpecs(
                              launchSpecs: launchSpecs,
                              modelState: acpModelState,
                              agentSectionLabel: l10n.acp.modelSectionAgent,
                              launchSectionLabel: l10n.acp.modelSectionLaunch,
                              modelContextWindowLabel: agentContextWindowLabel,
                            );
                      return ListenableBuilder(
                        listenable: Listenable.merge([
                          composeController,
                          voiceController,
                          if (composeClip != null) composeClip!,
                        ]),
                        builder: (context, _) {
                          final composeTextEmpty =
                              composeController.text.trim().isEmpty &&
                              !(composeClip?.collapsed ?? false);
                          final effectiveWorking =
                              (memberWorking || turnStarting || remoteBusy) &&
                              !userStoppedTurn;
                          final seatLocked =
                              permissionWaiting || acpPermissionWaiting;
                          final canSubmit =
                              !seatLocked && !composeTextEmpty && !isSubmitting;
                          // Terminal-less ACP: the compose Stop is the only
                          // in-flight turn control — it must drive the runtime's
                          // cancel, not the PTY interrupt path. Show it whenever
                          // a turn is in flight (empty compose), even when the
                          // seat is not memberWorking.
                          final showAcpStop =
                              acpRuntime != null &&
                              acpTurnInFlight &&
                              composeTextEmpty;
                          final showRemoteStop =
                              remoteBusy &&
                              composeTextEmpty &&
                              !userStoppedTurn;
                          final showComposeStop =
                              showAcpStop ||
                              showRemoteStop ||
                              shouldShowComposeStop(
                                memberWorking: memberWorking,
                                supportsTurnInterrupt: supportsTurnInterrupt,
                                composeTextEmpty: composeTextEmpty,
                                userStoppedTurn: userStoppedTurn,
                                turnStarting: turnStarting,
                                editOperationInFlight: editOperationInFlight,
                              );
                          return WorkspaceComposeCard(
                            controller: composeController,
                            focusNode: composeFocusNode,
                            clip: composeClip,
                            hint: effectiveWorking
                                ? l10n.session.followUpAddPlaceholder
                                : l10n.session.historyComposeHint,
                            canSubmit: canSubmit,
                            isSubmitting: isSubmitting,
                            onSubmit: () => unawaited(
                              onSubmit(
                                composeClip?.composeMessage(
                                      composeController.text.trim(),
                                    ) ??
                                    composeController.text.trim(),
                              ),
                            ),
                            onChanged: (_) {},
                            chrome: BoundComposeChrome(
                              composeEnabled: !seatLocked,
                              onRemapDeadTarget: onRemapDeadTarget,
                              onRetry: onRetry,
                              sessionConnectInProgress:
                                  sessionConnectInProgress,
                              floating: true,
                              identityLabel: identityLabel,
                              identityIcon: session.isSimple
                                  ? Icons.psychology_outlined
                                  : Icons.groups_outlined,
                              modelPresetLabel: modelChipLabel,
                              modelChipLeading: CliBrandIcon(
                                cli: lockedCli,
                                size: context.tpIconSizes.sm,
                                borderRadius: 4,
                                showBorder: false,
                              ),
                              modelCascadeSpecs: cascadeSpecs,
                              moreOptions: moreOptions,
                              securityModeLabel: l10n.securityMode,
                              onModelCascadeSelected: (v) => unawaited(
                                _onCascadeSelected(
                                  context: context,
                                  session: session,
                                  team: team,
                                  sameCliPresets: sameCliPresets,
                                  lockedCli: lockedCli,
                                  selectedMemberId: selectedMemberId,
                                  acpRuntime: acpRuntime,
                                  value: v,
                                ),
                              ),
                              permissionControl:
                                  showAcpSecurityControl(acpModeState)
                                  ? sessionAcpPermissionControl(
                                      context: context,
                                      session: liveSession,
                                      selectedMemberId: selectedMemberId,
                                      l10n: l10n,
                                      runtime: acpRuntime,
                                    )
                                  : null,
                              teamSettingsTooltip: showTeamSettings
                                  ? l10n.team.settings
                                  : null,
                              onTeamSettings:
                                  showTeamSettings && liveTeam != null
                                  ? () => unawaited(
                                      _openTeamSettings(
                                        context: context,
                                        team: liveTeam,
                                        workspaceId: session.workspaceId,
                                      ),
                                    )
                                  : null,
                              showTeamSettingsAttention: teamSettingsAttention,
                              showStop: showComposeStop,
                              onStop: showComposeStop
                                  ? () {
                                      if (showAcpStop) {
                                        // Mirror the PTY stop semantics: a
                                        // cancelled turn must not auto-fire
                                        // the queued follow-ups.
                                        chat.pauseFollowUpQueue(
                                          session.sessionId,
                                          shellMemberId,
                                        );
                                        acpRuntime?.cancelTurn();
                                        return;
                                      }
                                      if (showRemoteStop) {
                                        final protocol = _maybeReadProtocol(
                                          context,
                                        );
                                        final memberId = remoteBusyMemberId
                                            ?.trim();
                                        chat.pauseFollowUpQueue(
                                          session.sessionId,
                                          shellMemberId,
                                        );
                                        if (protocol != null &&
                                            memberId != null &&
                                            memberId.isNotEmpty) {
                                          unawaited(
                                            protocol
                                                .cancelTurn(
                                                  sessionId: session.sessionId,
                                                  memberId: memberId,
                                                )
                                                .then((result) {
                                                  if (!context.mounted ||
                                                      result.ok) {
                                                    return;
                                                  }
                                                  ScaffoldMessenger.maybeOf(
                                                    context,
                                                  )?.showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                        result.code,
                                                      ),
                                                    ),
                                                  );
                                                }),
                                          );
                                        }
                                        return;
                                      }
                                      onUserStoppedTurn?.call();
                                      unawaited(
                                        _handleComposeStop(
                                          context: context,
                                          sessionId: session.sessionId,
                                          shellMemberId: shellMemberId,
                                        ),
                                      );
                                    }
                                  : null,
                            ),
                            dropTarget: dropTarget,
                            deferFieldMount: false,
                            attachTooltip: l10n.workspace.chatLandingAttach,
                            voiceTooltip: l10n.workspace.chatLandingVoice,
                            voiceCancelTooltip:
                                l10n.workspace.chatLandingVoiceCancel,
                            voiceStopTooltip:
                                l10n.workspace.chatLandingVoiceStop,
                            isVoiceListening: voiceController.isListening,
                            voiceElapsed: voiceController.elapsed,
                            voiceSoundLevel: voiceController.soundLevel,
                            onAttach: onAttach,
                            onVoice: () {
                              if (isSubmitting) return;
                              unawaited(
                                voiceController
                                    .toggle(Localizations.localeOf(context))
                                    .then((ok) {
                                      if (!context.mounted) return;
                                      if (ok) {
                                        composeFocusNode.requestFocus();
                                        return;
                                      }
                                      final input = voiceController.input;
                                      if (input == null) return;
                                      AppToast.show(
                                        context,
                                        message: composeVoiceInitFailureMessage(
                                          context.l10n,
                                          input,
                                        ),
                                        variant: TpToastVariant.warning,
                                      );
                                    }),
                              );
                            },
                            onVoiceCancel: () =>
                                unawaited(voiceController.cancel()),
                            onVoiceStop: () =>
                                unawaited(voiceController.stop()),
                            onPasteImage: onPasteImage,
                            workspaceRoot: workspaceRoot,
                            skills: skills,
                            plugins: plugins,
                            slashBundle: slashBundle,
                            skillSyntax: skillSyntax,
                            nativeCommands: nativeCommands,
                            onOpenAtFile: (path) {
                              unawaited(
                                context.read<WorkbenchEditorOpener>().openFile(
                                  session.workspaceId,
                                  path,
                                  preview: true,
                                  fs: filesystemForComposeAtFileOpen(
                                    path,
                                    workspaceFilesystem: homeStorageOf(
                                      context,
                                    ).fs,
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // -- Helpers (instance methods) -------------------------------------------

  /// Mirrors the old delivery-recovery slot: sit above the compose card.
  ///
  /// Only when a launch failure is stored — never for ordinary send/connect.
  /// While Retry is in flight the same card stays up with a spinner.
  List<Widget> _composeLaunchErrorStrip(
    BuildContext context, {
    required TpSpacing spacing,
  }) {
    final failure = presentSessionLaunchFailure(launchError);
    if (!shouldShowSessionLaunchErrorBanner(
          launchError: launchError,
          sessionConnectInProgress: sessionConnectInProgress,
        ) ||
        failure == null) {
      return const [];
    }
    return [
      SessionLaunchErrorBanner(
        view: failure,
        onRetry: onRetry,
        onRemapDeadTarget: onRemapDeadTarget,
        isRetrying: sessionConnectInProgress,
      ),
      SizedBox(height: spacing.sm),
    ];
  }

  String _followUpSeatKey(String sessionId, String memberId) =>
      followUpSeatKey(sessionId, memberId);

  ComposeFileDropIngestor _buildDropTarget(
    BuildContext context,
    String root,
    ComposeTextController controller,
  ) {
    return ComposeFileDropIngestor(
      workspaceRoot: root,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
      onInsertReferences: (references) {
        insertComposeReferences(controller, references);
      },
    );
  }

  // -- Live team (scoped to session's team profile) ------------------------

  TeamProfile? _readLiveTeam(BuildContext context) {
    if (session.isSimple) return null;
    final teamId = session.sessionTeam.trim();
    if (teamId.isEmpty) return null;
    return seatSelect<LaunchProfileCubit, TeamProfile?>(context, (c) {
      final profile = c.byId(teamId);
      return profile is TeamProfile ? profile : null;
    });
  }

  ExpertHubState? _readExpertHubState(BuildContext context) {
    try {
      return seatSelect<ExpertHubCubit, ExpertHubState>(
        context,
        (c) => ExpertHubState(allMembers: c.state.allMembers),
      );
    } on ProviderNotFoundException {
      return null;
    }
  }

  // -- Locked CLI ----------------------------------------------------------

  static AgentId _lockedCli({
    required AppSession session,
    required TeamProfile? team,
    required List<CliPreset> presets,
    required String selectedMemberId,
  }) {
    if (session.isSimple) {
      return session.cli == null ? kDefaultAgentId : session.cli!;
    }
    if (team == null) return kDefaultAgentId;
    final memberId = _effectiveMemberId(session, selectedMemberId, team);
    final member = _selectedMember(team, memberId);
    return SessionMemberCliResolver.resolve(
      persistedSession: session,
      team: team,
      memberId: memberId.isNotEmpty ? memberId : (member?.id ?? ''),
      globalPresets: presets,
      cliForMember: (t, id, {List<CliPreset> globalPresets = const []}) {
        final m = (member != null && member.id == id)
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
        return t.cli;
      },
    );
  }

  static String _effectiveMemberId(
    AppSession session,
    String selectedMemberId,
    TeamProfile? team,
  ) {
    if (session.isSimple || team == null) return '';
    final mid = selectedMemberId.trim();
    if (mid.isNotEmpty) return mid;
    return team.members.where(TeamMemberNaming.isTeamLead).firstOrNull?.id ??
        team.members.firstOrNull?.id ??
        '';
  }

  static TeamMemberConfig? _selectedMember(TeamProfile? team, String memberId) {
    if (team == null) return null;
    final mid = memberId;
    if (mid.isEmpty) return null;
    return team.members.where((m) => m.id == mid).firstOrNull;
  }

  // -- Selected preset id --------------------------------------------------

  static List<TpActionMenuSpec> teamPresetMenuSpecs({
    required BuildContext context,
    required List<CliPreset> presets,
    required String? selectedPresetId,
    required String emptyHintLabel,
  }) {
    return [
      if (presets.isEmpty)
        TpActionMenuSpec.item(
          value: null,
          icon: Icons.terminal_outlined,
          label: emptyHintLabel,
          enabled: false,
        )
      else
        for (final preset in presets)
          TpActionMenuSpec.item(
            value: preset.id,
            iconWidget: CliBrandIcon(
              cli: preset.cli,
              size: TpActionMenuMetrics.iconSize(context),
              borderRadius: 4,
              showBorder: false,
            ),
            label: preset.name,
            selected: preset.id == selectedPresetId,
          ),
      if (presets.isNotEmpty) const TpActionMenuSpec.divider(),
      TpActionMenuSpec.item(
        value: ComposeModelPresetChipAction.configureProviders,
        icon: Icons.settings_outlined,
        label: context.l10n.workspace.cliProviderConfig,
      ),
    ];
  }

  static String? _selectedPresetId({
    required AppSession session,
    required TeamProfile? team,
    required String selectedMemberId,
  }) {
    if (session.isSimple) {
      final id = session.presetId.trim();
      return id.isEmpty ? null : id;
    }
    final memberId = _effectiveMemberId(session, selectedMemberId, team);
    final fromOverride = session
        .continueOverrides
        .memberOverrides[memberId]
        ?.presetId
        ?.trim();
    if (fromOverride != null && fromOverride.isNotEmpty) return fromOverride;
    final member = _selectedMember(team, memberId);
    if (member == null) return null;
    if (member.inheritsTeamPreset) {
      final teamPreset = team?.activePresetId?.trim() ?? '';
      return teamPreset.isEmpty ? null : teamPreset;
    }
    if (member.hasExplicitPreset) {
      final id = member.activePresetId?.trim() ?? '';
      return id.isEmpty ? null : id;
    }
    return null;
  }

  // -- Identity label ------------------------------------------------------

  static String? resolveIdentityLabel({
    required AppSession session,
    required TeamProfile? team,
    required ExpertHubState? hubState,
    required String expertFallback,
  }) {
    if (!session.isSimple) {
      final name = team?.name.trim() ?? '';
      return name.isEmpty ? null : name;
    }
    final key = session.expertKey.trim();
    if (key.isEmpty) return null;
    // The built-in "default" expert means no expert was selected; showing its
    // name in the compose identity chip is just noise, so hide the chip.
    if (key == kBuiltinDefaultExpertKey) return null;
    return ExpertMemberResolver.labelForKey(
      key: key,
      fallbackLabel: expertFallback,
      hubState: hubState,
    );
  }

  // -- Workspace for settings ----------------------------------------------

  Workspace _workspaceForSettings(BuildContext context) {
    return context
            .read<ChatCubit>()
            .state
            .workspaces
            .where((w) => w.workspaceId == workspace.workspaceId)
            .firstOrNull ??
        workspace;
  }

  // -- Actions (read cubits from context) ----------------------------------

  static Future<void> _onPresetSelected({
    required BuildContext context,
    required String presetId,
    required AppSession session,
    required TeamProfile? team,
    required List<CliPreset> sameCliPresets,
    required AgentId lockedCli,
    required String selectedMemberId,
    AcpChatRuntimeCubit? acpRuntime,
  }) async {
    final chatCubit = context.read<ChatCubit>();
    final live = _cubitSession(chatCubit, session.sessionId) ?? session;
    final preset = sameCliPresets.where((p) => p.id == presetId).firstOrNull;
    if (preset == null) return;
    final memberId = live.isSimple
        ? null
        : _effectiveMemberId(live, selectedMemberId, team);
    if (!live.isSimple && (memberId == null || memberId.isEmpty)) return;
    try {
      final ok = await chatCubit.setSessionContinuePreset(
        sessionId: live.sessionId,
        preset: preset,
        memberId: memberId,
        lockedCli: lockedCli,
      );
      if (!ok && context.mounted) {
        _toastContinueSaveFailed(context);
        return;
      }
      if (context.mounted) {
        unawaited(context.read<CliPresetsCubit>().markPresetUsed(presetId));
        await _offerRestartAfterIdentitySwitch(
          context,
          session: live,
          memberId: memberId,
          previousProvider: live.provider,
          acpRuntime: acpRuntime,
        );
      }
    } on Object {
      if (context.mounted) _toastContinueSaveFailed(context);
    }
  }

  static Future<void> _onCascadeSelected({
    required BuildContext context,
    required AppSession session,
    required TeamProfile? team,
    required List<CliPreset> sameCliPresets,
    required AgentId lockedCli,
    required String selectedMemberId,
    required AcpChatRuntimeCubit? acpRuntime,
    required Object? value,
  }) async {
    if (value is AcpModelPick) {
      final runtime = acpRuntime;
      if (runtime == null) return;
      await _switchAcpModel(
        context: context,
        runtime: runtime,
        sessionId: session.sessionId,
        modelId: value.modelId,
      );
      return;
    }
    if (value is String && value.isNotEmpty) {
      await _onPresetSelected(
        context: context,
        presetId: value,
        session: session,
        team: team,
        sameCliPresets: sameCliPresets,
        lockedCli: lockedCli,
        selectedMemberId: selectedMemberId,
        acpRuntime: acpRuntime,
      );
      return;
    }
    final tuple = decodeComposeCascadeValue(value);
    if (tuple != null) {
      await _applyContinueCustom(
        context,
        session: session,
        provider: tuple.providerId,
        namespace: tuple.namespace,
        model: tuple.modelId,
        effort: tuple.effort,
        acpRuntime: acpRuntime,
      );
      return;
    }
    if (value is CascadeCustomModelRequest) {
      final modelId = await showComposeCustomModelIdDialog(
        context,
        title: context.l10n.compose.cascadeCustomModelIdTitle,
        confirmLabel: context.l10n.confirm,
        initial: session.model,
      );
      if (!context.mounted || modelId == null || modelId.isEmpty) return;
      await _applyContinueCustom(
        context,
        session: session,
        provider: value.providerId,
        namespace: value.namespace,
        model: composeCustomModelRef(value.namespace, modelId),
        effort: session.effort,
        acpRuntime: acpRuntime,
      );
      return;
    }
    if (value is CascadeContextWindowEditRequest) {
      await showComposeContextWindowEditor(context, request: value);
      return;
    }
    if (value is CascadeContextWindowPick) {
      await applyComposeContextWindowPick(context, request: value);
      return;
    }
    if (value == ComposeModelPresetChipAction.savePreset) {
      final cli = session.cli ?? kDefaultAgentId;
      showDialog<void>(
        context: context,
        builder: (_) => CliPresetEditDialog(
          draft: CliPreset(
            id: '',
            name: '',
            cli: cli,
            provider: session.provider,
            model: session.model,
            effort: session.effort,
            createdAt: 0,
            updatedAt: 0,
          ),
        ),
      );
      return;
    }
    if (value == ComposeModelPresetChipAction.manage) {
      showDialog<void>(
        context: context,
        builder: (_) => const CliPresetsManageDialog(),
      );
      return;
    }
    if (value == ComposeModelPresetChipAction.configureProviders) {
      openCliPresetProviderConfig(context, cli: lockedCli);
    }
  }

  static Future<void> _switchAcpModel({
    required BuildContext context,
    required AcpChatRuntimeCubit runtime,
    required String sessionId,
    required String modelId,
  }) async {
    if (modelId.isEmpty) return;
    final ok = await runtime.setModel(modelId);
    if (!ok) {
      if (!context.mounted) return;
      AppToast.show(
        context,
        message: context.l10n.acp.modelSwitchFailed,
        variant: TpToastVariant.warning,
      );
      return;
    }
    if (!context.mounted) return;
    // Keep the session's launch identity in sync: the agent persists the model
    // in its own session store, but a fresh `session/new` (no resume) would
    // otherwise start from the old launch config.
    await _persistAcpModelChoice(
      context,
      runtime: runtime,
      sessionId: sessionId,
      modelId: modelId,
    );
  }

  static Future<void> _switchAcpMode({
    required BuildContext context,
    required AcpChatRuntimeCubit runtime,
    required Object? value,
  }) async {
    if (value is! AcpModePick) return;
    final ok = await runtime.setMode(value.modeId);
    if (ok || !context.mounted) return;
    AppToast.show(
      context,
      message: context.l10n.acp.modeSwitchFailed,
      variant: TpToastVariant.warning,
    );
  }

  static Future<void> _switchAcpConfig({
    required BuildContext context,
    required AcpChatRuntimeCubit runtime,
    required Object? value,
  }) async {
    final ok = switch (value) {
      AcpConfigPick(:final optionId, :final value) =>
        await runtime.setConfigOption(optionId, value),
      AcpConfigTogglePick(:final optionId, :final value) =>
        await runtime.setBooleanConfigOption(optionId, value),
      _ => true,
    };
    if (ok || !context.mounted) return;
    AppToast.show(
      context,
      message: context.l10n.acp.configSwitchFailed,
      variant: TpToastVariant.warning,
    );
  }

  static Future<void> _persistAcpModelChoice(
    BuildContext context, {
    required AcpChatRuntimeCubit runtime,
    required String sessionId,
    required String modelId,
  }) async {
    final chatCubit = context.read<ChatCubit>();
    final live = _cubitSession(chatCubit, sessionId);
    if (live == null || !live.isSimple) return;
    final slash = modelId.indexOf('/');
    final namespace = slash > 0 ? modelId.substring(0, slash) : '';
    final bare = slash > 0 ? modelId.substring(slash + 1) : modelId;
    final ref = acpPersistedModelRef(
      state: runtime.state.modelState,
      namespace: namespace,
      model: bare,
    );
    if (ref == live.model) return;
    await chatCubit.setSessionContinueCustom(
      sessionId: sessionId,
      provider: live.provider,
      model: ref,
      effort: live.effort,
    );
  }

  /// Switches the live ACP agent to the session's persisted provider/model.
  ///
  /// Returns true when the agent advertised that exact model and accepted it,
  /// meaning the switch is live and no restart is needed. An effort-only change
  /// (same model) returns false so the restart still re-stages the config.
  static Future<bool> _applyAcpLaunchModel({
    required AcpChatRuntimeCubit runtime,
    required AppSession live,
    required String namespace,
  }) async {
    final state = runtime.state.modelState;
    if (state == null) return false;
    final target = acpModelIdForLaunch(
      state: state,
      namespace: namespace,
      model: live.model,
    );
    if (target == null || target == state.currentId) return false;
    return runtime.setModel(target);
  }

  static Future<void> _applyContinueCustom(
    BuildContext context, {
    required AppSession session,
    required String provider,
    required String model,
    required String effort,
    String namespace = '',
    AcpChatRuntimeCubit? acpRuntime,
  }) async {
    final chatCubit = context.read<ChatCubit>();
    final live = _cubitSession(chatCubit, session.sessionId);
    if (live == null) {
      if (context.mounted) _toastContinueSaveFailed(context);
      return;
    }
    try {
      final ok = await chatCubit.setSessionContinueCustom(
        sessionId: live.sessionId,
        provider: provider,
        model: acpPersistedModelRef(
          state: acpRuntime?.state.modelState,
          namespace: namespace,
          model: model,
        ),
        effort: effort,
      );
      if (!ok && context.mounted) {
        _toastContinueSaveFailed(context);
        return;
      }
      if (context.mounted) {
        await _offerRestartAfterIdentitySwitch(
          context,
          session: live,
          memberId: null,
          previousProvider: live.provider,
          namespace: namespace,
          acpRuntime: acpRuntime,
        );
      }
    } on Object {
      if (context.mounted) _toastContinueSaveFailed(context);
    }
  }

  /// After a successful provider/model switch, the running terminal keeps the
  /// old materialized config. For ACP seats the agent can switch to the picked
  /// model in place; only when the provider row changed (new credentials /
  /// endpoint), the agent does not advertise that id, or only the effort
  /// changed does the seat need a restart. PTY seats always restart.
  static Future<void> _offerRestartAfterIdentitySwitch(
    BuildContext context, {
    required AppSession session,
    required String? memberId,
    required String previousProvider,
    String namespace = '',
    AcpChatRuntimeCubit? acpRuntime,
  }) async {
    final chatCubit = context.read<ChatCubit>();
    final sessionId = session.sessionId;
    if (session.isSimple && acpRuntime != null) {
      final live = _cubitSession(chatCubit, sessionId);
      // A provider row change must re-materialize that row's credentials and
      // endpoint, and an effort change is part of the launch config, so neither
      // can be replaced by a live model switch.
      final providerChanged =
          live != null && live.provider.trim() != previousProvider.trim();
      final effortChanged =
          live != null && live.effort.trim() != session.effort.trim();
      if (!providerChanged &&
          !effortChanged &&
          live != null &&
          await _applyAcpLaunchModel(
            runtime: acpRuntime,
            live: live,
            namespace: namespace,
          )) {
        return;
      }
    }
    if (!context.mounted) return;
    final running = session.isSimple
        ? chatCubit.isSessionRunning(sessionId)
        : (memberId?.isNotEmpty == true &&
              chatCubit.isMemberRunning(
                sessionId: sessionId,
                memberId: memberId!,
              ));
    if (!running) return;
    final restartNow =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => TpDialog(
            maxWidth: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TpDialogHeader(
                  title: dialogContext.l10n.continueSwitchRestartTitle,
                  onClose: () => Navigator.pop(dialogContext, false),
                ),
                const SizedBox(height: 16),
                Text(dialogContext.l10n.continueSwitchRestartBody),
                TpDialogActions(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: Text(
                        dialogContext.l10n.continueSwitchRestartLater,
                      ),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: Text(dialogContext.l10n.continueSwitchRestartNow),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ) ??
        false;
    if (!restartNow || !context.mounted) return;
    if (session.isSimple) {
      final repo = context.read<SessionRepository>();
      // Terminal-less ACP seats are not `shells`, so the PTY disconnect
      // below cannot tear them down. Close the runtime first or attach reuses
      // the old process/config and the switch never lands.
      if (isAcpChatSession(session)) {
        await chatCubit.discardPersonalAcpRuntime(sessionId);
      }
      await chatCubit.restartWorkspaceSession(
        PersonalSessionConnect(workspaceId: session.workspaceId),
        repo: repo,
      );
      return;
    }
    if (memberId == null || memberId.isEmpty) return;
    if (isAcpChatSeat(session, memberId)) {
      await chatCubit.discardAcpSeat(sessionId, memberId);
    } else {
      chatCubit.discardMemberTerminal(sessionId, memberId);
    }
    await chatCubit.ensureMemberTerminalForView(sessionId, memberId);
  }

  static Future<void> _openTeamSettings({
    required BuildContext context,
    required TeamProfile team,
    required String workspaceId,
  }) async {
    final chatCubit = context.read<ChatCubit>();
    final ws = chatCubit.state.workspaces
        .where((w) => w.workspaceId == workspaceId)
        .firstOrNull;
    if (ws == null) return;
    if (!context.mounted) return;
    await showLandingTeamSettingsDialog(context, workspace: ws, team: team);
  }

  static SessionProtocolController? _maybeReadProtocol(BuildContext context) {
    try {
      return context.read<SessionProtocolController>();
    } on Object {
      return null;
    }
  }

  static Future<void> _handleComposeStop({
    required BuildContext context,
    required String sessionId,
    required String shellMemberId,
  }) async {
    final chat = context.read<ChatCubit>();
    final edit = chat.seatEditFor(sessionId);
    if (edit.isCancellable) {
      // The edit transaction owns the seat: cancelling it also rolls the
      // branch back, so the turn-interrupt path must not run on top.
      edit.cancel();
      return;
    }
    chat.pauseFollowUpQueue(sessionId, shellMemberId);
    await chat.interruptSelectedMemberTurn(
      sessionId: sessionId,
      memberId: shellMemberId,
    );
  }

  static AppSession? _cubitSession(ChatCubit cubit, String sessionId) {
    for (final s in cubit.state.sessions) {
      if (s.sessionId == sessionId) return s;
    }
    return null;
  }

  static void _toastContinueSaveFailed(BuildContext context) {
    AppToast.show(
      context,
      message: context.l10n.session.historyContinueSaveFailed,
      variant: TpToastVariant.warning,
    );
  }

  static ConfigBundle _slashBundle({
    required String workspaceRoot,
    required ConfigBundle workspaceBundle,
    required AppSession session,
    required TeamProfile? team,
    required ExpertHubState? hubState,
  }) {
    final isPersonal = session.sessionTeam.trim().isEmpty;
    final draft = LandingLaunchContext(
      isPersonal: isPersonal,
      presetId: isPersonal
          ? (session.presetId.trim().isEmpty ? null : session.presetId)
          : null,
      teamId: isPersonal ? null : session.sessionTeam,
      expertKey: session.expertKey.trim().isEmpty ? null : session.expertKey,
      workingDirectoryPath: workspaceRoot,
      cli: isPersonal ? session.cli : null,
      provider: isPersonal ? session.provider : null,
      model: isPersonal ? session.model : null,
      effort: isPersonal ? session.effort : null,
    );
    return slashBundleForLanding(
      draft: draft,
      team: team,
      workspace: workspaceBundle,
      hubState: hubState,
    );
  }
}

/// Rebuilds [builder]'s subtree whenever the live model catalog of the locked
/// CLI changes, so open cascade menus pick up refreshed candidates in place.
class _CascadeCatalogLive extends StatefulWidget {
  const _CascadeCatalogLive({
    required this.registry,
    required this.cli,
    required this.enabled,
    required this.builder,
  });

  final AgentCapabilityCatalog registry;
  final AgentId cli;
  final bool enabled;
  final Widget Function(
    BuildContext context,
    CascadeCatalogListenable? catalog,
  )
  builder;

  @override
  State<_CascadeCatalogLive> createState() => _CascadeCatalogLiveState();
}

class _CascadeCatalogLiveState extends State<_CascadeCatalogLive> {
  CascadeCatalogListenable? _listenable;

  void _syncAttachments() {
    if (!widget.enabled) {
      _listenable?.detach();
      return;
    }
    (_listenable ??= CascadeCatalogListenable(
      registry: widget.registry,
    )).attach([widget.cli]);
  }

  @override
  void initState() {
    super.initState();
    _syncAttachments();
  }

  @override
  void didUpdateWidget(covariant _CascadeCatalogLive oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cli != widget.cli ||
        oldWidget.registry != widget.registry ||
        oldWidget.enabled != widget.enabled) {
      _syncAttachments();
    }
  }

  @override
  void dispose() {
    _listenable?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final listenable = _listenable;
    if (listenable == null) return widget.builder(context, null);
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) => widget.builder(context, listenable),
    );
  }
}
