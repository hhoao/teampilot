import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../../widgets/home_storage_scope.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_ui/shared_ui.dart';
import '../../../widgets/app_toast/app_toast.dart';

import '../../../cubits/app_provider_cubit.dart';
import '../../../cubits/chat_cubit.dart';
import '../../../cubits/ai_feature_settings_cubit.dart';
import '../../../cubits/cli_presets_cubit.dart';
import '../../../cubits/expert_hub_cubit.dart';
import '../../../cubits/launch_profile_cubit.dart';
import '../../../cubits/plugin_cubit.dart';
import '../../../cubits/session_preferences_cubit.dart';
import '../../../cubits/skill_cubit.dart';
import '../../../cubits/worktree_cubit.dart';
import '../../../models/landing_launch_context.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../models/ai_feature_setting.dart';
import '../../../models/cli_binary_kind.dart';
import '../../../models/workspace.dart';
import '../../../models/git_worktree.dart';
import '../../../services/acp/acp_config_option_probe.dart';
import '../../../services/acp/acp_session.dart';
import '../../../services/chat/launch/session/team_config_launch_validator.dart';
import '../../../services/chat/conversation/compose/compose_at_file_refs.dart';
import '../../../services/chat/conversation/compose/compose_clip.dart';
import '../../../services/chat/conversation/compose/compose_draft.dart';
import '../../../services/chat/conversation/compose/compose_draft_cache.dart';
import '../../../services/chat/conversation/compose/compose_file_attach.dart';
import '../../../services/file_selection/show_local_file_selection.dart';
import '../../../services/chat/conversation/compose/compose_file_drop_ingestor.dart';
import '../../../services/chat/conversation/compose/compose_landing_bundle.dart';
import '../../../services/chat/conversation/compose/compose_text_controller.dart';
import '../../../services/chat/conversation/compose/compose_text_edit.dart';
import '../../../services/chat/conversation/compose/compose_voice_input.dart';
import '../../../services/remote/remote_cli_requirements.dart';
import '../../../services/storage/home_storage.dart';
import '../../../services/expert_hub/expert_capability_resolver.dart';
import '../../../services/expert_hub/expert_hub_recent_store.dart';
import '../../../services/expert_hub/local_expert_store.dart';
import '../../../services/expert_hub/expert_landing_preflight.dart';
import '../../../services/expert_hub/expert_member_resolver.dart';
import '../../../services/cli/preset_resolver.dart';
import '../../../utils/ui/format_tokens.dart';
import '../../../pages/home_workspace/home_workspace_route.dart';
import '../../../utils/logging/logger.dart';
import '../../../utils/workspace/landing_draft_resolver.dart';
import '../../../utils/workspace/workspace_path_utils.dart';
import '../../../services/storage/home_target_controller.dart';
import '../../../services/team_config/team_landing_recent_store.dart';
import '../../../widgets/cli/cli_brand_icon.dart';
import '../../../widgets/compose/compose_chrome.dart';
import '../../../widgets/compose/compose_model_preset_chip.dart';
import '../../../widgets/compose/context_window_edit_dialog.dart';
import '../../../widgets/compose/simple_custom_launch_dialog.dart';
import '../../../widgets/compose/workspace_compose_card.dart';
import '../../../services/chat/launch/pre_send/workspace_landing_launch_gate.dart';
import '../../../services/workbench/workbench_editor_opener.dart';
import '../../../repositories/workspace_project_config_repository.dart';
import '../../expert_hub/expert_landing_chip_menu.dart';
import '../../expert_hub/expert_landing_picker_sheet.dart';
import '../../expert_hub/expert_landing_preflight_feedback.dart';
import '../../team_hub/team_landing_chip_menu.dart';
import '../../team_hub/team_landing_picker_sheet.dart';
import 'acp_compose_permission.dart';
import '../../chat/session_config_menu.dart';
import '../../chat/session_mode_menu.dart';
import 'acp_launch_defaults.dart';
import 'config/cli_preset_edit_dialog.dart';
import 'config/cli_preset_provider_navigation.dart';
import 'config/cli_presets_manage_dialog.dart';
import 'landing_auto_worktree.dart';
import 'landing_selection_menu.dart';
import 'workspace_landing_generate_settings_dialog.dart';
import 'workspace_landing_launch_feedback.dart';
import 'workspace_landing_selectors.dart';
import 'workspace_landing_team_settings_dialog.dart';
import 'local_cli_readiness_banner.dart';
import 'remote_cli_machine_readiness_panel.dart';

enum _LandingConversationMode { team, simple }

/// What landing knows about the agent's own session options.
final class _LandingAcpConfig {
  const _LandingAcpConfig({
    this.snapshot,
    this.pending = false,
    this.probeable = false,
  });
  const _LandingAcpConfig.none()
    : snapshot = null,
      pending = false,
      probeable = false;

  /// Null means "not known yet"; empty means the agent offers nothing.
  final AcpProbeSnapshot? snapshot;

  /// The probe is still running, so the app-owned rows are standing in.
  final bool pending;

  /// This launch speaks ACP, so a `session/new` probe can describe its
  /// options. The menu offers a load / reload row only when true.
  final bool probeable;

  List<AcpConfigOptionDescriptor> get configOptions =>
      snapshot?.configOptions ?? const [];
}

typedef LandingComposeSubmit =
    void Function(String message, LandingLaunchContext draft);

/// Unbound compose host: draft / enhance / voice / attach / drop / submit.
///
/// No Landing page chrome (back button, full-bleed shell). Optionally shows
/// the project/worktree [WorkspaceLandingHeaderRow] when [showLocationHeader]
/// is true (Landing page); Ask AI leaves it false.
class UnboundComposeBody extends StatefulWidget {
  const UnboundComposeBody({
    required this.workspace,
    required this.onSubmit,
    this.isSubmitting = false,
    this.disabled = false,
    this.initialText,
    this.initialTextRevision = 0,
    this.referencedSessionId,
    this.landingFocusRevision = 0,
    this.deferFieldMount = false,
    this.showLocationHeader = false,
    super.key,
  });

  final Workspace workspace;
  final LandingComposeSubmit onSubmit;
  final bool isSubmitting;
  final bool disabled;
  final String? initialText;
  final int initialTextRevision;
  final String? referencedSessionId;

  /// Advances on explicit Landing entry (workbench New Conversation / new
  /// chat). Every change (including the first non-zero value) focuses the
  /// compose field; 0 leaves the workspace start page untouched.
  final int landingFocusRevision;
  final bool deferFieldMount;

  /// When true, renders [WorkspaceLandingHeaderRow] above the compose card
  /// (Landing page). Ask AI keeps this false.
  final bool showLocationHeader;

  @override
  State<UnboundComposeBody> createState() => _UnboundComposeBodyState();
}

class _UnboundComposeBodyState extends State<UnboundComposeBody> {
  final _controller = ComposeTextController();
  final _clip = ComposeClip();
  late final FocusNode _focusNode;
  late final ComposeVoiceInput _voiceInput;
  var _suppressDraftSync = false;

  /// Set on the tap frame so the send control reacts before the async launch
  /// gate (remote CLI probes, config reads) returns. Reset by the submit
  /// wrapper once the launch is handed off or the gate blocks it.
  var _submitInFlight = false;

  bool get _isSubmitting => widget.isSubmitting || _submitInFlight;

  var _conversationMode = _LandingConversationMode.simple;
  var _generateLaunch = false;
  String? _selectedPresetId;
  AgentId? _selectedCli;
  String? _selectedProvider;
  String? _selectedModel;
  String? _selectedEffort;

  /// ACP mode picked on landing; empty means "use the first declared mode".
  String? _selectedAcpMode;

  /// ACP session config picks made on landing, keyed by option id.
  Map<String, String> _selectedAcpConfig = const {};

  /// `cli|provider` pairs whose config-option probe was already kicked, so a
  /// rebuild cannot spawn another one.
  final Set<String> _configProbeKicked = {};

  /// Kicked probes that already finished. A finished probe that still reports
  /// no options must stop the loading row instead of spinning forever.
  final Set<String> _configProbeSettled = {};

  /// Last declared-option count logged per `cli|provider`, to keep the debug
  /// line from repeating on every rebuild.
  final Map<String, int> _configRowsLogged = {};
  String? _selectedTeamId;
  String? _selectedExpertKey;

  var _voiceListening = false;
  var _voiceSoundLevel = 0.0;
  var _discardVoiceTranscript = false;
  TextEditingValue? _voiceInsertBaseline;
  Stopwatch? _voiceStopwatch;
  Timer? _voiceTimer;
  String? _selectedProjectPath;
  String? _selectedWorktreePath;
  bool _autoCreateWorktree = false;
  List<RuntimeTarget> _runtimeTargets = const [];
  Future<void>? _runtimeTargetsLoad;
  late final _registry = AgentCatalogScope.of(context);
  late final _acpProbe = AcpConfigOptionProbeService(
    storage: homeStorageOf(context),
    registry: _registry,
    // Probe the same binary a real launch runs: Claude's ACP entry point is the
    // adapter, not the `claude` CLI, so the CLI path must go through the
    // package's `agentExecutable` (or a stored adapter path) first.
    adapterPathResolver: (cli) =>
        context.read<SessionPreferencesCubit>().resolveAcpAdapterPath(cli),
  );
  late final _providerCatalog = _registry.hostEnvironment.providerCatalogOf(
    homeStorageOf(context),
  );
  late final _launchGate = WorkspaceLandingLaunchGate(
    registry: _registry,
    teamConfigValidator: TeamConfigLaunchValidator(
      isOfficialProvider: (cli, providerId) async {
        final id = providerId.trim();
        if (id.isEmpty) return false;
        final provider = await _providerCatalog.findById(cli, id);
        return provider != null &&
            (provider.isOfficial ||
                provider.category == AppProviderCategory.official);
      },
    ),
    storage: homeStorageOf(context),
    homeTargetResolver: _homeTargetForLaunch,
    localBinaryKnown: (cli, kind) {
      // Mocks / non-app shells may not expose local readiness; treat a probe
      // failure as "unknown" so the gate never blocks on infrastructure.
      try {
        final prefs = context.read<SessionPreferencesCubit>();
        // Discovery not finished yet (or Android, where it never runs): treat
        // binaries as unknown rather than missing.
        if (!prefs.localDiscoveryCompleted) return true;
        return switch (kind) {
          CliBinaryKind.cli => prefs.hasKnownCliExecutable(cli),
          CliBinaryKind.adapter =>
            prefs.hasKnownAcpAdapter(cli) ||
                prefs.configuredAcpAdapterPath(cli).trim().isNotEmpty,
        };
      } on Object {
        return true;
      }
    },
    // Mixed-team local members run ACP chat when the CLI settings default says
    // so; the adapter must exist on this device too.
    memberAcpSeed: (cli) => readAcpDefault(context, cli),
  );
  WorkspaceLandingLaunchBlock? _launchWarningBlock;
  int _teamLaunchReadinessGeneration = 0;
  ConfigBundle _workspaceProjectBundle = const ConfigBundle();
  int _workspaceBundleGeneration = 0;
  String? _lastRouteExpert;
  late final _expertRecentStore = ExpertHubRecentStore(
    storage: homeStorageOf(context),
  );
  List<String> _recentExpertKeys = const [];
  late final _teamRecentStore = TeamLandingRecentStore(
    storage: homeStorageOf(context),
  );
  List<String> _recentTeamIds = const [];
  CascadeCatalogListenable? _cascadeCatalog;

  HomeStorage get _homeStorage => homeStorageOf(context);

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
    _voiceInput = ComposeVoiceInput(
      onFinalTranscript: (text) {
        if (!mounted || _discardVoiceTranscript) return;
        if (_voiceInsertBaseline != null) {
          _controller.value = _voiceInsertBaseline!;
        }
        _controller.value = insertTextAtSelection(
          _controller,
          text,
          separatorBefore: ' ',
          separatorAfter: ' ',
        );
        _voiceInsertBaseline = null;
        setState(() {});
      },
      onListeningChanged: (listening) {
        if (!mounted) return;
        _applyVoiceListening(listening);
      },
      onSoundLevel: (level) {
        if (!mounted) return;
        setState(() => _voiceSoundLevel = level);
      },
      onError: (error) {
        if (!mounted) return;
        final l10n = context.l10n;
        final message = speechRecognitionErrorIsPermissionDenied(error)
            ? l10n.workspace.chatLandingVoicePermissionDenied
            : l10n.workspace.chatLandingVoiceUnavailable;
        AppToast.show(
          context,
          message: message,
          variant: TpToastVariant.warning,
        );
        _applyVoiceListening(false);
      },
    );
    // Speech init is deferred to first mic tap (_toggleVoice) so workspace
    // open does not block on speech_to_text platform channels.
    final seed = widget.initialText;
    if (seed != null && seed.isNotEmpty) {
      _setComposeText(seed);
    } else if (widget.initialText == null) {
      // Restore the cached landing draft so navigating away and back does not
      // lose typed text. Ask AI (initialText != null) never reads the cache.
      final draft = composeDraftCache.landingDraft(
        widget.workspace.workspaceId,
      );
      if (draft != null && draft.isNotEmpty) {
        _setComposeDraft(draft);
      }
    }
    _controller.addListener(_syncComposeDraft);
    if (widget.initialText == null) {
      unawaited(_hydrateComposeDraft());
    }
    unawaited(_loadDraft());
    unawaited(_loadWorkspaceProjectBundle());
    unawaited(_loadRecentExperts());
    unawaited(_loadRecentTeams());
    if (widget.landingFocusRevision > 0) {
      _requestComposeFocus();
    }
  }

  /// Focuses the compose field after an explicit Landing entry. The field is
  /// deferred-mounted (`TpDeferredMountShell`), so this may run before the
  /// [FocusNode] is attached — Flutter remembers the request and applies it
  /// when the node is reparented into the field.
  void _requestComposeFocus() {
    if (!mounted) return;
    _focusNode.requestFocus();
  }

  /// Keeps [composeDraftCache] in sync with the compose field on every change
  /// (typing, voice insert, enhance). No setState — the field's own onChanged
  /// rebuilds; this fires for programmatic edits too.
  void _syncComposeDraft() {
    if (_suppressDraftSync) return;
    unawaited(
      composeDraftCache.saveLanding(
        widget.workspace.workspaceId,
        ComposeDraft(
          text: _controller.text,
          tokens: _controller.document.tokens,
        ),
        storage: _homeStorage,
      ),
    );
  }

  Future<void> _hydrateComposeDraft() async {
    final draft = await composeDraftCache.hydrateLanding(
      widget.workspace.workspaceId,
      shouldSeed: () => mounted && _controller.text.isEmpty,
      storage: _homeStorage,
    );
    if (!mounted ||
        _controller.text.isNotEmpty ||
        draft == null ||
        draft.isEmpty) {
      return;
    }
    _setComposeDraft(draft);
  }

  void _setComposeDraft(ComposeDraft draft) {
    _suppressDraftSync = true;
    try {
      _controller.value = TextEditingValue(
        text: draft.text,
        selection: TextSelection.collapsed(offset: draft.text.length),
      );
      _controller.restoreDocument(draft.tokens);
    } finally {
      _suppressDraftSync = false;
    }
  }

  void _setComposeText(String text) {
    _suppressDraftSync = true;
    try {
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    } finally {
      _suppressDraftSync = false;
    }
  }

  Future<void> _loadRecentExperts() async {
    final keys = await _expertRecentStore.loadOrderedKeys();
    if (!mounted) return;
    setState(() => _recentExpertKeys = keys);
  }

  Future<void> _loadRecentTeams() async {
    final ids = await _teamRecentStore.loadOrderedKeys();
    if (!mounted) return;
    setState(() => _recentTeamIds = ids);
  }

  void _applyVoiceListening(bool listening) {
    if (listening) {
      _discardVoiceTranscript = false;
      _voiceInsertBaseline ??= _controller.value;
      final needsRebuild = !_voiceListening || _voiceStopwatch == null;
      _voiceListening = true;
      if (_voiceStopwatch == null) _startVoiceSessionClock();
      if (needsRebuild && mounted) setState(() {});
      return;
    }
    if (!_voiceListening && _voiceStopwatch == null) return;
    if (_discardVoiceTranscript) {
      _voiceInsertBaseline = null;
    }
    _voiceListening = false;
    _stopVoiceSessionClock();
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cascadeCatalog ??= CascadeCatalogListenable(
      registry: AgentCatalogScope.of(context),
    );
    _runtimeTargetsLoad ??= _loadRuntimeTargets();
    _reloadDraftIfRouteExpertChanged();
  }

  void _reloadDraftIfRouteExpertChanged() {
    // GoRouterState.of walks up to the enclosing GoRoute page and throws when
    // there is none: widget tests mount landing under a plain MaterialApp, and
    // Selection → Ask AI mounts it inside a showDialog route.
    final location = GoRouter.maybeOf(context)?.state.uri.toString();
    if (location == null) return;
    final routeExpert = HomeWorkspaceRoute.expert(location);
    if (routeExpert == _lastRouteExpert) return;
    _lastRouteExpert = routeExpert;
    if (routeExpert == null) return;
    unawaited(_loadDraft());
  }

  @override
  void didUpdateWidget(covariant UnboundComposeBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace.workspaceId != widget.workspace.workspaceId) {
      unawaited(_loadWorkspaceProjectBundle());
    }
    final nextInitialText = widget.initialText;
    final prefillChanged =
        oldWidget.initialText != nextInitialText ||
        oldWidget.initialTextRevision != widget.initialTextRevision ||
        oldWidget.referencedSessionId != widget.referencedSessionId;
    if (prefillChanged) {
      if (nextInitialText != null && nextInitialText.isNotEmpty) {
        _setComposeText(nextInitialText);
      } else if (oldWidget.referencedSessionId != null &&
          _controller.text == oldWidget.initialText) {
        _setComposeText('');
      }
    }
    if (oldWidget.landingFocusRevision != widget.landingFocusRevision) {
      _requestComposeFocus();
    }
    if (!mapEquals(
          oldWidget.workspace.memberTargetsByTeam,
          widget.workspace.memberTargetsByTeam,
        ) ||
        oldWidget.workspace.updatedAt != widget.workspace.updatedAt) {
      _scheduleTeamLaunchReadinessCheck();
    }
  }

  /// Latest workspace manifest (member machine pins) from [ChatCubit].
  Workspace _workspaceForLaunch() {
    final id = widget.workspace.workspaceId;
    return context.read<ChatCubit>().state.workspaces.firstWhere(
      (w) => w.workspaceId == id,
      orElse: () => widget.workspace,
    );
  }

  Future<void> _loadRuntimeTargets() async {
    try {
      final targets = await context
          .read<HomeTargetController>()
          .listWorkspaceTargets();
      if (!mounted) return;
      setState(() => _runtimeTargets = targets);
      _scheduleTeamLaunchReadinessCheck();
    } on Object {
      // HomeTargetController unavailable outside the app shell.
    }
  }

  RuntimeTarget _homeTargetForLaunch() {
    try {
      return context.read<HomeTargetController>().current;
    } on Object {
      return RuntimeTarget.local();
    }
  }

  void _startVoiceSessionClock() {
    _voiceStopwatch = Stopwatch()..start();
    _voiceSoundLevel = 0;
    _voiceTimer?.cancel();
    _voiceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _stopVoiceSessionClock() {
    _voiceTimer?.cancel();
    _voiceTimer = null;
    _voiceStopwatch?.stop();
    _voiceStopwatch = null;
    _voiceSoundLevel = 0;
  }

  Duration get _voiceElapsed => _voiceStopwatch?.elapsed ?? Duration.zero;

  @override
  void dispose() {
    _stopVoiceSessionClock();
    _cascadeCatalog?.dispose();
    _voiceInput.dispose();
    _controller.removeListener(_syncComposeDraft);
    _clip.dispose();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _attachFiles() async {
    if (_isSubmitting) return;
    await pickAndInsertComposeFileReferences(
      controller: _controller,
      workspaceRoot: _activeLaunchDirectory(),
      usesPosixPaths: _homeStorage.usesPosixPaths,
      filesystem: _homeStorage.fs,
      pickPaths: () => showLocalFileSelection(
        context,
        options: const TpFileSelectionOptions(allowMultiple: true),
      ),
    );
    if (!mounted) return;
    setState(() {});
    _focusNode.requestFocus();
  }

  ComposeFileDropIngestor _composeDropIngestor() {
    return ComposeFileDropIngestor(
      workspaceRoot: _activeLaunchDirectory(),
      usesPosixPaths: _homeStorage.usesPosixPaths,
      onInsertReferences: _insertComposeReferences,
    );
  }

  void _insertComposeReferences(List<String> references) {
    insertComposeReferences(_controller, references);
    if (!mounted) return;
    setState(() {});
    _focusNode.requestFocus();
  }

  Future<bool> _pasteComposeImage() async {
    if (_isSubmitting) return false;
    final pasted = await pasteComposeImageAttachment(
      controller: _controller,
      workspaceRoot: _activeLaunchDirectory(),
      usesPosixPaths: _homeStorage.usesPosixPaths,
    );
    if (pasted && mounted) setState(() {});
    return pasted;
  }

  Future<void> _toggleVoice() async {
    if (_isSubmitting) return;

    final available = await _voiceInput.initialize();
    if (!mounted) return;
    if (!available) {
      AppToast.show(
        context,
        message: composeVoiceInitFailureMessage(context.l10n, _voiceInput),
        variant: TpToastVariant.warning,
      );
      return;
    }

    final started = await _voiceInput.toggleListening(
      preferredLocale: Localizations.localeOf(context),
    );
    if (!mounted) return;
    if (!started && !_voiceInput.isSessionActive) return;
    if (started || _voiceInput.isSessionActive) {
      _focusNode.requestFocus();
    }
  }

  Future<void> _cancelVoice() async {
    if (!_voiceListening && !_voiceInput.isSessionActive) return;
    _discardVoiceTranscript = true;
    await _voiceInput.endSession(discard: true);
  }

  Future<void> _stopVoice() async {
    if (!_voiceListening && !_voiceInput.isSessionActive) return;
    _discardVoiceTranscript = false;
    await _voiceInput.endSession(discard: false);
  }

  Future<void> _loadWorkspaceProjectBundle() async {
    final generation = ++_workspaceBundleGeneration;
    try {
      // Shim-era fallback: constructs against the bound home context until
      // the workspace bundle is threaded from the parent (removed in 6-C).
      final config = await WorkspaceProjectConfigRepository(
        storage: _homeStorage,
      ).load(widget.workspace.workspaceId);
      if (!mounted || generation != _workspaceBundleGeneration) return;
      setState(() => _workspaceProjectBundle = config.bundle);
    } on Object {
      if (!mounted || generation != _workspaceBundleGeneration) return;
      setState(() => _workspaceProjectBundle = const ConfigBundle());
    }
  }

  ConfigBundle _slashBundleForDraft(
    LandingLaunchContext draft,
    List<TeamProfile> teams,
    ExpertHubState? hubState,
  ) {
    TeamProfile? team;
    if (!draft.isPersonal) {
      final teamId = draft.teamId?.trim() ?? '';
      if (teamId.isNotEmpty) {
        team = teams.where((t) => t.id == teamId).firstOrNull;
      }
    }
    return slashBundleForLanding(
      draft: draft,
      team: team,
      workspace: _workspaceProjectBundle,
      hubState: hubState,
    );
  }

  /// CLI that will receive the composed prompt: the selected preset's CLI
  /// (simple) or the team lead's CLI (team).
  AgentId? _cliForDraft({
    required List<CliPreset> presets,
    required TeamProfile? selectedTeam,
  }) {
    AgentId? cli;
    if (_conversationMode == _LandingConversationMode.simple) {
      final preset = presets
          .where((p) => p.id == _selectedPresetId)
          .firstOrNull;
      cli = preset == null ? _selectedCli : preset.cli;
    } else if (selectedTeam != null) {
      final lead = selectedTeam.members
          .where(TeamMemberNaming.isTeamLead)
          .firstOrNull;
      cli = lead == null
          ? selectedTeam.cli
          : memberLaunchCli(
              team: selectedTeam,
              member: lead,
              globalPresets: presets,
            );
    }
    return cli;
  }

  Future<void> _loadDraft() async {
    final draft = await resolveLandingDraft(
      workspaceId: widget.workspace.workspaceId,
      storage: _homeStorage,
    );
    if (!mounted) return;

    // Drop stale prefs keys so the chip cannot show "none selected" while
    // still holding a dead expertKey.
    var expertKey = draft.expertKey;
    final rawExpert = expertKey?.trim() ?? '';
    if (rawExpert.isNotEmpty) {
      ExpertHubCubit? hubCubit;
      try {
        hubCubit = context.read<ExpertHubCubit>();
      } on ProviderNotFoundException {
        hubCubit = null;
      }
      final resolved = await ExpertMemberResolver.resolveMember(
        key: rawExpert,
        localStore: LocalExpertStore(
          fs: _homeStorage.fs,
          dirOverride: _homeStorage.paths.memberHubLocalTemplatesDir,
        ),
        hubState: hubCubit?.state,
        cubit: hubCubit,
      );
      if (!mounted) return;
      if (resolved == null) expertKey = null;
    }

    final cleaned = identical(expertKey, draft.expertKey)
        ? draft
        : draft.copyWith(expertKey: expertKey);
    final presets = context.read<CliPresetsCubit>().state.presets;
    final seeded = seedLandingDraftPresetDefault(cleaned, presets);
    setState(() => _applyDraft(seeded));
    if (!identical(cleaned, draft) || seeded.presetId != cleaned.presetId) {
      _persistDraft();
    }
    await _syncActiveProjectFromDraft();
    // Sync may return early after dispose; do not touch context/setState.
    if (!mounted) return;
    _scheduleTeamLaunchReadinessCheck();
  }

  Future<void> _syncActiveProjectFromDraft() async {
    final projectPath = _projectResolver().resolveSelectedProjectPath();
    if (projectPath.trim().isEmpty) return;
    try {
      final cubit = context.read<WorktreeCubit>();
      // WorktreeCubit is bound by WorkspaceToolsScopeSync once the tools plane
      // resolves (loading stays true until that first bind+load completes).
      if (cubit.state.loading) {
        await cubit.stream.firstWhere((s) => !s.loading);
        if (!mounted) return;
      }
      await cubit.selectProject(
        projectPath,
        preferWorktreePath: _selectedWorktreePath,
      );
      if (!mounted) return;
      final worktreePath = _worktreeResolver(
        cubit.state,
      ).resolveSelectedWorktreePath();
      setState(() => _selectedWorktreePath = worktreePath);
    } on ProviderNotFoundException {
      // Landing rendered outside the workspace split pane.
    }
  }

  void _scheduleTeamLaunchReadinessCheck() {
    if (!mounted) return;
    final generation = ++_teamLaunchReadinessGeneration;
    unawaited(_refreshLaunchReadiness(generation));
  }

  Future<void> _refreshLaunchReadiness(int generation) async {
    if (!mounted || generation != _teamLaunchReadinessGeneration) return;
    final workspace = _workspaceForLaunch();
    final draft = _currentDraft();
    final presets = context.read<CliPresetsCubit>().state.presets;
    final readiness = context.read<ChatCubit>().remoteCliReadiness;

    if (_conversationMode == _LandingConversationMode.simple) {
      WorkspaceLandingLaunchBlock? remoteBlock;
      if (readiness != null && _runtimeTargets.isNotEmpty) {
        final projectPath = _projectResolver().resolveSelectedProjectPath();
        remoteBlock = await _launchGate.asyncRemoteCliBlockForSimple(
          workspace: workspace,
          draft: draft,
          projectFolderPath: projectPath,
          globalPresets: presets,
          selectableTargets: _runtimeTargets,
          readiness: readiness,
          home: _homeTargetForLaunch(),
        );
      }
      if (!mounted || generation != _teamLaunchReadinessGeneration) return;
      setState(() {
        _launchWarningBlock = remoteBlock;
      });
      return;
    }

    final teams = context.read<LaunchProfileCubit>().state.teams;
    final team = _selectedTeamProfile(teams);
    if (team == null) {
      if (!mounted || generation != _teamLaunchReadinessGeneration) return;
      setState(() {
        _launchWarningBlock = const TeamNotSelectedLaunchBlock();
      });
      return;
    }
    final sync = _launchGate.syncBlock(
      workspace: workspace,
      draft: draft,
      team: team,
    );
    if (sync != null) {
      if (!mounted || generation != _teamLaunchReadinessGeneration) return;
      setState(() {
        _launchWarningBlock = sync;
      });
      return;
    }
    final configBlock = await _launchGate.asyncBlock(
      team: team,
      globalPresets: presets,
    );
    if (!mounted || generation != _teamLaunchReadinessGeneration) return;
    if (configBlock != null) {
      setState(() {
        _launchWarningBlock = configBlock;
      });
      return;
    }

    final remoteBlock = readiness == null
        ? null
        : await _launchGate.asyncRemoteCliBlock(
            workspace: workspace,
            team: team,
            globalPresets: presets,
            selectableTargets: _runtimeTargets,
            readiness: readiness,
          );
    if (!mounted || generation != _teamLaunchReadinessGeneration) return;
    setState(() {
      _launchWarningBlock = remoteBlock;
    });
  }

  WorkspaceLandingLaunchBlock? _resolveLaunchWarningBlock(TeamProfile? team) {
    if (_launchWarningBlock is RemoteCliMissingLaunchBlock) {
      return _launchWarningBlock;
    }
    // Generation mode has no concrete-team requirement (mirrors _canSubmit
    // and the generation branch of _submitAfterLaunchGate) — no blocked tooltip.
    if (_conversationMode != _LandingConversationMode.team || _generateLaunch) {
      return null;
    }
    final sync = _launchGate.syncBlock(
      workspace: _workspaceForLaunch(),
      draft: _currentDraft(),
      team: team,
    );
    if (sync != null) return sync;
    if (_launchWarningBlock is TeamConfigIncompleteLaunchBlock) {
      return _launchWarningBlock;
    }
    return null;
  }

  void _applyDraft(LandingLaunchContext draft) {
    _conversationMode = draft.isPersonal
        ? _LandingConversationMode.simple
        : _LandingConversationMode.team;
    _generateLaunch = draft.generateLaunch;
    _selectedTeamId = draft.teamId;
    _selectedPresetId = draft.presetId;
    _selectedCli = draft.cli;
    _selectedProvider = draft.provider;
    _selectedModel = draft.model;
    _selectedEffort = draft.effort;
    _selectedAcpMode = draft.acpMode;
    _selectedAcpConfig = draft.acpConfig;
    _selectedExpertKey = draft.expertKey?.trim().isNotEmpty == true
        ? draft.expertKey!.trim()
        : null;
    _selectedProjectPath = draft.projectFolderPath?.trim().isNotEmpty == true
        ? draft.projectFolderPath!.trim()
        : null;
    _selectedWorktreePath =
        draft.workingDirectoryPath?.trim().isNotEmpty == true
        ? draft.workingDirectoryPath!.trim()
        : null;
    _autoCreateWorktree = draft.autoCreateWorktree;

    if ((_selectedTeamId == null || _selectedTeamId!.isEmpty) &&
        _conversationMode == _LandingConversationMode.team) {
      final teams = context.read<LaunchProfileCubit>().state.teams;
      if (teams.isNotEmpty) _selectedTeamId = teams.first.id;
    }

    if (draft.isPersonal) {
      _selectedPresetId ??= draft.presetId;
    }
  }

  WorktreeState? _worktreeState(BuildContext context) {
    try {
      final bits = context
          .select<WorktreeCubit, (String, List<GitWorktree>, String, bool)>(
            (c) => (
              c.state.repoPath,
              c.state.worktrees,
              c.state.currentWorktreePath,
              c.state.loading,
            ),
          );
      return WorktreeState(
        repoPath: bits.$1,
        worktrees: bits.$2,
        currentWorktreePath: bits.$3,
        loading: bits.$4,
      );
    } on ProviderNotFoundException {
      return null;
    }
  }

  WorkspaceLandingProjectResolver _projectResolver() {
    return WorkspaceLandingProjectResolver(
      workspace: widget.workspace,
      usesPosixPaths: _homeStorage.usesPosixPaths,
      runtimeTargets: _runtimeTargets,
      storedProjectPath: _selectedProjectPath,
    );
  }

  WorkspaceLandingWorktreeResolver _worktreeResolver(
    WorktreeState? worktreeState,
  ) {
    final projectPath = _projectResolver().resolveSelectedProjectPath();
    WorktreeCubit? cubit;
    try {
      cubit = context.read<WorktreeCubit>();
    } on ProviderNotFoundException {
      cubit = null;
    }
    return WorkspaceLandingWorktreeResolver(
      projectPath: projectPath,
      usesPosixPaths: _homeStorage.usesPosixPaths,
      worktreeState: worktreeState,
      storedWorktreePath: _selectedWorktreePath,
      cachedWorktrees: cubit?.worktreesForProject(projectPath) ?? const [],
    );
  }

  Future<void> _selectProject(Object? value) async {
    if (value is! String || value.trim().isEmpty) return;
    final path = normalizeWorkspacePath(
      value,
      usesPosixPaths: _homeStorage.usesPosixPaths,
    );
    setState(() {
      _selectedProjectPath = path;
      _selectedWorktreePath = null;
      _autoCreateWorktree = false;
    });
    try {
      final cubit = context.read<WorktreeCubit>();
      await cubit.selectProject(
        path,
        preferWorktreePath: _selectedWorktreePath,
      );
      if (!mounted) return;
      final worktreePath = _worktreeResolver(
        cubit.state,
      ).resolveSelectedWorktreePath();
      setState(() => _selectedWorktreePath = worktreePath);
      cubit.setCurrentWorktree(worktreePath);
    } on ProviderNotFoundException {
      // Landing rendered outside the workspace split pane.
    }
    _persistDraft();
    _scheduleTeamLaunchReadinessCheck();
  }

  void _selectWorktree(Object? value) {
    if (value == kLandingAutoCreateWorktree) {
      setState(() => _autoCreateWorktree = true);
      _persistDraft();
      return;
    }
    if (value is! String || value.trim().isEmpty) return;
    final path = normalizeWorkspacePath(
      value,
      usesPosixPaths: _homeStorage.usesPosixPaths,
    );
    setState(() {
      _autoCreateWorktree = false;
      _selectedWorktreePath = path;
    });
    _persistDraft();
    try {
      context.read<WorktreeCubit>().setCurrentWorktree(path);
    } on ProviderNotFoundException {
      // Landing rendered outside the workspace split pane.
    }
  }

  void _syncLaunchFromWorktree(WorktreeState state) {
    final projectPath = _projectResolver().resolveSelectedProjectPath();
    if (!workspacePathsEqual(
      state.repoPath,
      projectPath,
      usesPosixPaths: _homeStorage.usesPosixPaths,
    )) {
      return;
    }
    final path = normalizeWorkspacePath(
      state.currentWorktreePath,
      usesPosixPaths: _homeStorage.usesPosixPaths,
    );
    if (path.isEmpty) return;
    final resolver = _worktreeResolver(state);
    if (!resolver.options.any(
      (o) => workspacePathsEqual(
        o.path,
        path,
        usesPosixPaths: _homeStorage.usesPosixPaths,
      ),
    )) {
      return;
    }
    final stored = _selectedWorktreePath?.trim() ?? '';
    if (stored.isNotEmpty &&
        workspacePathsEqual(
          stored,
          path,
          usesPosixPaths: _homeStorage.usesPosixPaths,
        )) {
      return;
    }
    setState(() => _selectedWorktreePath = path);
    _persistDraft();
  }

  String _activeLaunchDirectory() {
    WorktreeState? worktreeState;
    try {
      worktreeState = context.read<WorktreeCubit>().state;
    } on ProviderNotFoundException {
      worktreeState = null;
    }
    return _worktreeResolver(worktreeState).resolveSelectedWorktreePath();
  }

  LandingLaunchContext _currentDraft() {
    WorktreeState? worktreeState;
    try {
      worktreeState = context.read<WorktreeCubit>().state;
    } on ProviderNotFoundException {
      worktreeState = null;
    }
    final projectResolver = _projectResolver();
    final selectedProjectPath = projectResolver.resolveSelectedProjectPath();
    final worktreeResolver = _worktreeResolver(worktreeState);
    final selectedWorktreePath = worktreeResolver.resolveSelectedWorktreePath();
    final isSimple = _conversationMode == _LandingConversationMode.simple;
    final presets = context.read<CliPresetsCubit>().state.presets;
    final launchCli = isSimple
        ? _cliForDraft(presets: presets, selectedTeam: null)
        : null;
    final homeTarget = _homeTargetForLaunch();
    final projectTarget = projectFolderTarget(
      workspace: widget.workspace,
      projectFolderPath: selectedProjectPath,
      home: homeTarget,
      usesPosixPaths: _homeStorage.usesPosixPaths,
    );
    final acpLaunch = willLaunchAcp(
      executionCapabilities: _registry.executionCapabilities,
      cli: launchCli,
      requested: readAcpDefault(context, launchCli),
      targetId: projectTarget?.id ?? homeTarget.id,
    );
    return LandingLaunchContext(
      isPersonal: isSimple,
      acp: acpLaunch,
      generateLaunch: !isSimple && _generateLaunch,
      presetId: _selectedPresetId,
      teamId: _selectedTeamId,
      expertKey: isSimple ? _selectedExpertKey : null,
      projectFolderPath: selectedProjectPath.trim().isEmpty
          ? null
          : selectedProjectPath,
      workingDirectoryPath: selectedWorktreePath.trim().isEmpty
          ? null
          : selectedWorktreePath,
      // Keep custom four-tuple across Simple↔Team switches (ignored on Team submit).
      cli: _selectedCli,
      provider: _selectedProvider,
      model: _selectedModel,
      effort: _selectedEffort,
      // Only an explicit pick is persisted: an untouched landing must not
      // override the agent's own configured default mode. A declared `mode`
      // option is the landing control, and its pick rides `session/set_mode`
      // (see [_launchAcpMode]).
      acpMode: acpLaunch ? _launchAcpMode(launchCli, presets) : null,
      acpConfig: acpLaunch ? _launchAcpConfig(launchCli, presets) : const {},
      autoCreateWorktree: _autoCreateWorktree,
    );
  }

  /// The mode the operator actually picked, or null when the chip was never
  /// touched. A pick the current policy no longer offers is dropped.
  String? _pickedAcpMode(List<AcpModeDescriptor> modes) {
    final picked = _selectedAcpMode;
    if (picked == null) return null;
    for (final mode in modes) {
      if (mode.id == picked) return picked;
    }
    return null;
  }

  /// The declared mode landing displays: the pick when it is still offered,
  /// else the package default the launch policy allows, else the package's
  /// first entry (a preview, replaced by the agent's real `currentModeId` once
  /// the session opens).
  AcpModeDescriptor? _currentAcpMode(AgentId? cli, List<AcpModeDescriptor> modes) {
    if (modes.isEmpty) return null;
    for (final mode in modes) {
      if (mode.id == _selectedAcpMode) return mode;
    }
    final preferred = cli == null
        ? null
        : visibleAcpDefaultValue(
            'mode',
            _registry
                .capability<AcpPreferenceDefaultsCapability>(cli)
                ?.preferredAcpValues['mode'],
            fullAccess: _landingFullAccess,
          );
    for (final mode in modes) {
      if (mode.id == preferred) return mode;
    }
    return modes.first;
  }

  void _persistDraft() {
    unawaited(
      persistLandingDraft(
        widget.workspace.workspaceId,
        _currentDraft(),
        storage: _homeStorage,
      ),
    );
  }

  bool get _canSubmit {
    if (widget.disabled || _isSubmitting) return false;
    if (_launchWarningBlock is RemoteCliMissingLaunchBlock) return false;
    // Generation mode skips concrete-team gates (mirrors the submit branch):
    // the builder session resolves the generator itself, so no team selection
    // or team-config readiness is required to submit.
    if (_conversationMode == _LandingConversationMode.team && _generateLaunch) {
      return true;
    }
    if (_conversationMode == _LandingConversationMode.team) {
      final teams = context.read<LaunchProfileCubit>().state.teams;
      final team = _selectedTeamProfile(teams);
      if (_launchGate.syncBlock(
            workspace: _workspaceForLaunch(),
            draft: _currentDraft(),
            team: team,
            globalPresets: context.read<CliPresetsCubit>().state.presets,
          ) !=
          null) {
        return false;
      }
      if (_launchWarningBlock is TeamConfigIncompleteLaunchBlock) {
        return false;
      }
    }
    return true;
  }

  void _submit() {
    if (_isSubmitting) return;
    // Paint the submitting state on the tap frame — the launch gate below may
    // await remote CLI probes, and a silent button reads as an ignored tap.
    setState(() => _submitInFlight = true);
    unawaited(_submitAfterLaunchGate());
  }

  Future<void> _submitAfterLaunchGate() async {
    try {
      await _runLaunchGateSubmit();
    } finally {
      if (mounted && _submitInFlight) {
        setState(() => _submitInFlight = false);
      }
    }
  }

  Future<void> _runLaunchGateSubmit() async {
    final text = _clip.composeMessage(_controller.text.trim());
    // Uses the parent flag only: [_submitInFlight] is already set here.
    if (text.isEmpty || widget.disabled || widget.isSubmitting) return;

    // Generation mode branches before concrete-team readiness/machine gates:
    // no selected-team validation, no streaming New-Team overlay.
    if (_conversationMode == _LandingConversationMode.team && _generateLaunch) {
      widget.onSubmit(text, _currentDraft());
      _clip.clear();
      return;
    }

    final presets = context.read<CliPresetsCubit>().state.presets;
    final draft = _currentDraft();
    final workspace = _workspaceForLaunch();
    final team = _conversationMode == _LandingConversationMode.team
        ? _selectedTeamProfile(context.read<LaunchProfileCubit>().state.teams)
        : null;

    // Local host binaries (CLI / ACP adapter) are checked before any IO-backed
    // gate: a missing local binary fails at PTY spawn otherwise.
    final localBlock = _launchGate.localBlock(
      workspace: workspace,
      draft: draft,
      team: team,
      globalPresets: presets,
    );
    if (localBlock != null) {
      showWorkspaceLandingLaunchBlock(context, localBlock);
      return;
    }

    if (_conversationMode == _LandingConversationMode.team) {
      final sync = _launchGate.syncBlock(
        workspace: workspace,
        draft: draft,
        team: team,
        globalPresets: presets,
      );
      if (!mounted) return;
      if (sync != null) {
        showWorkspaceLandingLaunchBlock(context, sync);
        _scheduleTeamLaunchReadinessCheck();
        return;
      }

      if (_launchWarningBlock is TeamConfigIncompleteLaunchBlock) {
        showWorkspaceLandingLaunchBlock(context, _launchWarningBlock!);
        _scheduleTeamLaunchReadinessCheck();
        return;
      }

      if (_launchWarningBlock is RemoteCliMissingLaunchBlock) {
        showWorkspaceLandingLaunchBlock(context, _launchWarningBlock!);
        _scheduleTeamLaunchReadinessCheck();
        return;
      }

      if (team != null) {
        final configBlock = await _launchGate.asyncBlock(
          team: team,
          globalPresets: presets,
        );
        if (!mounted) return;
        if (configBlock != null) {
          setState(() {
            _launchWarningBlock = configBlock;
          });
          showWorkspaceLandingLaunchBlock(context, configBlock);
          return;
        }

        final readiness = context.read<ChatCubit>().remoteCliReadiness;
        if (readiness != null) {
          final remoteBlock = await _launchGate.asyncRemoteCliBlock(
            workspace: workspace,
            team: team,
            globalPresets: presets,
            selectableTargets: _runtimeTargets,
            readiness: readiness,
          );
          if (!mounted) return;
          if (remoteBlock != null) {
            setState(() {
              _launchWarningBlock = remoteBlock;
            });
            showWorkspaceLandingLaunchBlock(context, remoteBlock);
            return;
          }
        }

        setState(() {
          _launchWarningBlock = null;
        });
      }
    } else {
      final readiness = context.read<ChatCubit>().remoteCliReadiness;
      if (readiness != null) {
        final projectPath = _projectResolver().resolveSelectedProjectPath();
        final remoteBlock = await _launchGate.asyncRemoteCliBlockForSimple(
          workspace: workspace,
          draft: draft,
          projectFolderPath: projectPath,
          globalPresets: presets,
          selectableTargets: _runtimeTargets,
          readiness: readiness,
          home: _homeTargetForLaunch(),
        );
        if (!mounted) return;
        if (remoteBlock != null) {
          setState(() {
            _launchWarningBlock = remoteBlock;
          });
          showWorkspaceLandingLaunchBlock(context, remoteBlock);
          return;
        }
      }
      setState(() {
        _launchWarningBlock = null;
      });
    }

    widget.onSubmit(text, _currentDraft());
    _clip.clear();
  }

  /// Mirrors automation editor: default Simple landing to the first global preset.
  bool _seedFirstPresetIfNeeded() {
    if (_selectedPresetId?.trim().isNotEmpty == true) return false;
    if (_selectedCli != null) return false;
    final presets = context.read<CliPresetsCubit>().state.presets;
    final first = presets.firstOrNull;
    if (first == null) return false;
    _selectedPresetId = first.id;
    return true;
  }

  void _selectPreset(String presetId) {
    setState(
      () => _applyDraft(landingDraftSelectingPreset(_currentDraft(), presetId)),
    );
    unawaited(context.read<CliPresetsCubit>().markPresetUsed(presetId));
    _persistDraft();
    _scheduleTeamLaunchReadinessCheck();
  }

  Future<void> _applyCascadeLaunch(SimpleLaunchFourTuple tuple) async {
    setState(
      () => _applyDraft(
        landingDraftSelectingCustom(
          _currentDraft(),
          cli: tuple.cli,
          provider: tuple.providerId,
          model: tuple.modelId,
          effort: tuple.effort,
        ),
      ),
    );
    _persistDraft();
    _scheduleTeamLaunchReadinessCheck();
  }

  Future<void> _applyCustomModelId({
    required CascadeCustomModelRequest request,
  }) async {
    final modelId = await showComposeCustomModelIdDialog(
      context,
      title: context.l10n.compose.cascadeCustomModelIdTitle,
      confirmLabel: context.l10n.confirm,
      initial: _selectedModel ?? '',
    );
    if (!mounted || modelId == null || modelId.isEmpty) return;
    await _applyCascadeLaunch(
      SimpleLaunchFourTuple(
        cli: request.cli,
        providerId: request.providerId,
        namespace: request.namespace,
        modelId: composeCustomModelRef(request.namespace, modelId),
        effort: _selectedEffort ?? '',
      ),
    );
  }

  void _openSaveAsPresetDialog() {
    final draft = CliPreset(
      id: '',
      name: '',
      cli: (_selectedCli ?? kDefaultAgentId),
      provider: _selectedProvider ?? '',
      model: _selectedModel ?? '',
      effort: _selectedEffort ?? '',
      createdAt: 0,
      updatedAt: 0,
    );
    showDialog<void>(
      context: context,
      builder: (_) => CliPresetEditDialog(draft: draft),
    );
  }

  void _openPresetsManageDialog() {
    showDialog<void>(
      context: context,
      builder: (_) => const CliPresetsManageDialog(),
    );
  }

  void _selectTeam(String teamId) {
    setState(
      () => _applyDraft(landingDraftSelectingTeam(_currentDraft(), teamId)),
    );
    _persistDraft();
    _scheduleTeamLaunchReadinessCheck();
  }

  void _clearTeamSelection() {
    setState(() {
      _applyDraft(landingDraftClearingTeam(_currentDraft()));
      _seedFirstPresetIfNeeded();
    });
    _persistDraft();
    _scheduleTeamLaunchReadinessCheck();
  }

  void _clearExpertSelection() {
    setState(() => _applyDraft(landingDraftClearingExpert(_currentDraft())));
    _persistDraft();
  }

  void _selectExpert(String? expertKey) {
    setState(() {
      _applyDraft(landingDraftSelectingExpert(_currentDraft(), expertKey));
      _seedFirstPresetIfNeeded();
    });
    _persistDraft();
  }

  Future<void> _touchRecentTeam(String teamId) async {
    await _teamRecentStore.touch(teamId);
    await _loadRecentTeams();
  }

  Future<void> _openTeamPicker() async {
    final id = await showTeamLandingPickerSheet(
      context,
      selectedTeamId: _selectedTeamId,
      touchRecent: _teamRecentStore.touch,
    );
    if (!mounted || id == null) return;
    _selectTeam(id);
    unawaited(_touchRecentTeam(id));
  }

  void _onTeamChipSelected(Object? value) {
    if (value == TeamLandingChipAction.generateLaunch) {
      setState(
        () => _applyDraft(landingDraftSelectingGenerate(_currentDraft())),
      );
      _persistDraft();
      _scheduleTeamLaunchReadinessCheck();
      return;
    }
    if (value == TeamLandingChipAction.browseAll) {
      unawaited(_openTeamPicker());
      return;
    }
    if (value is String && value.isNotEmpty) {
      _selectTeam(value);
      unawaited(_touchRecentTeam(value));
    }
  }

  TeamProfile? _selectedTeamProfile(List<TeamProfile> teams) {
    final id = _selectedTeamId?.trim() ?? '';
    if (id.isEmpty) return null;
    return teams.where((team) => team.id == id).firstOrNull;
  }

  List<({String key, String name})> _recentExperts(ExpertHubState? hubState) {
    final recent = <({String key, String name})>[];
    for (final key in _recentExpertKeys) {
      final member = ExpertMemberResolver.resolve(key: key, hubState: hubState);
      final name = member?.name.trim() ?? '';
      if (name.isEmpty) continue;
      recent.add((key: key, name: name));
      if (recent.length >= kExpertLandingChipRecentLimit) break;
    }
    return recent;
  }

  List<({String id, String name})> _recentTeams(List<TeamProfile> teams) {
    final recent = <({String id, String name})>[];
    for (final id in _recentTeamIds) {
      final team = teams.where((t) => t.id == id).firstOrNull;
      final name = team?.name.trim() ?? '';
      if (name.isEmpty) continue;
      recent.add((id: id, name: name));
      if (recent.length >= kTeamLandingChipRecentLimit) break;
    }
    return recent;
  }

  ComposeSelectionTagSpec? _selectionTag(
    AppLocalizations l10n,
    ExpertHubState? hubState,
    TeamProfile? selectedTeam,
  ) {
    final kind = resolveLandingSelectionTagKind(
      isSimple: _conversationMode == _LandingConversationMode.simple,
      generateLaunch: _generateLaunch,
      expertKey: _selectedExpertKey,
    );
    if (kind == LandingSelectionTagKind.none) return null;
    final expertLabel = kind == LandingSelectionTagKind.expert
        ? ExpertMemberResolver.labelForKey(
            key: _selectedExpertKey,
            fallbackLabel: l10n.expert.hubNoneSelected,
            hubState: hubState,
          )
        : '';
    final label = resolveLandingSelectionTagLabel(
      kind: kind,
      expertLabel: expertLabel,
      teamName: selectedTeam?.name,
      selectTeamLabel: l10n.selectTeam,
      generateLabel: l10n.team.generateLaunch,
    );
    final icon = switch (kind) {
      LandingSelectionTagKind.none => Icons.psychology_outlined,
      LandingSelectionTagKind.expert => Icons.psychology_outlined,
      LandingSelectionTagKind.generate => Icons.auto_awesome_outlined,
      LandingSelectionTagKind.team => Icons.groups_outlined,
    };
    return ComposeSelectionTagSpec(
      icon: icon,
      label: label,
      clearTooltip: l10n.cancel,
      onClear: landingSelectionTagClearsExpert(kind)
          ? _clearExpertSelection
          : _clearTeamSelection,
    );
  }

  Future<void> _openGenerateSettings() async {
    final generatorSetting = context
        .read<AiFeatureSettingsCubit>()
        .state
        .settingFor(AiFeatureId.teamGenerate);
    final presets = context.read<CliPresetsCubit>().state.presets;
    await showWorkspaceLandingGenerateSettingsDialog(
      context,
      presets: presets,
      generatorSetting: generatorSetting,
    );
  }

  Future<void> _openTeamSettings(List<TeamProfile> teams) async {
    final team = _selectedTeamProfile(teams);
    if (team == null) return;
    final saved = await showLandingTeamSettingsDialog(
      context,
      workspace: _workspaceForLaunch(),
      team: team,
    );
    if (saved == true && mounted) {
      _scheduleTeamLaunchReadinessCheck();
    }
  }

  Future<void> _selectExpertWithPreflight(String expertKey) async {
    final trimmed = expertKey.trim();
    if (trimmed.isEmpty) {
      _selectExpert(null);
      return;
    }

    ExpertCapabilityResolver? resolver;
    try {
      resolver = context.read<ExpertCapabilityResolver>();
    } on ProviderNotFoundException {
      return;
    }

    final result = await selectLandingExpert(
      resolver: resolver,
      expertKey: trimmed,
    );
    if (!mounted) return;

    if (result.cleared) {
      _selectExpert(null);
      if (result.preflight?.notFound == true) {
        AppToast.show(
          context,
          message: context.l10n.expert.hubNotFound,
          variant: TpToastVariant.warning,
        );
      }
      return;
    }

    // Keep selection even when some deps fail (soft fail policy).
    _selectExpert(result.selectedKey);
    unawaited(_touchRecentExpert(trimmed));

    final pack = result.preflight?.pack;
    if (pack == null || !pack.hasFailures) return;
    final message = expertLandingPreflightToastMessage(
      context.l10n,
      expertName: pack.member.name,
      pack: pack,
    );
    if (message.isEmpty) return;
    AppToast.show(context, message: message, variant: TpToastVariant.warning);
  }

  Future<void> _touchRecentExpert(String expertKey) async {
    await _expertRecentStore.touch(expertKey);
    await _loadRecentExperts();
  }

  Future<void> _openExpertPicker() async {
    final key = await showExpertLandingPickerSheet(
      context,
      selectedKey: _selectedExpertKey,
    );
    if (!mounted || key == null) return;
    await _selectExpertWithPreflight(key);
  }

  void _onExpertChipSelected(Object? value) {
    if (value == ExpertLandingChipAction.clear) {
      _selectExpert(null);
      return;
    }
    if (value == ExpertLandingChipAction.browseAll) {
      unawaited(_openExpertPicker());
      return;
    }
    if (value is String && value.isNotEmpty) {
      unawaited(_selectExpertWithPreflight(value));
    }
  }

  ExpertHubState? _expertHubState(BuildContext context) {
    try {
      return context.select<ExpertHubCubit, ExpertHubState>(
        (c) => ExpertHubState(allMembers: c.state.allMembers),
      );
    } on ProviderNotFoundException {
      return null;
    }
  }

  String _autoChipLabel(
    BuildContext context,
    AppLocalizations l10n, {
    required List<CliPreset> presets,
  }) {
    final preset = presets.where((p) => p.id == _selectedPresetId).firstOrNull;
    final cli = _selectedCli;
    final registry = AgentCatalogScope.of(context);
    return simpleLaunchChipLabel(
      presetName: preset?.name,
      cli: cli,
      provider: _selectedProvider,
      model: providerModelLabel(
        cli == null ? null : registry.capability<ProviderCapability>(cli),
        providerId: _selectedProvider ?? '',
        modelId: _selectedModel ?? '',
      ),
      emptyLabel: l10n.workspace.chatLandingUsePreset,
    );
  }

  Widget? _autoChipLeading(
    BuildContext context, {
    required List<CliPreset> presets,
  }) {
    final preset = presets.where((p) => p.id == _selectedPresetId).firstOrNull;
    final AgentId? cli =
        preset?.cli ??
        _selectedCli ??
        (_selectedPresetId?.trim().isNotEmpty == true
            ? null
            : presets.firstOrNull?.cli);
    if (cli == null) return null;
    final icons = context.tpIconSizes;
    return CliBrandIcon(
      cli: cli,
      size: icons.sm,
      borderRadius: 4,
      showBorder: false,
    );
  }

  List<TpActionMenuSpec> _autoChipSpecs(
    AppLocalizations l10n, {
    required List<CliPreset> presets,
  }) {
    final registry = AgentCatalogScope.of(context);
    final providerCubit = context.read<AppProviderCubit>();
    final cliItems = registry.launchable
        .map((d) => d.id)
        .toList(growable: false);
    _cascadeCatalog?.attach(cliItems);
    final groups = resolveComposeCascadeCliGroups(
      registry: registry,
      providersByCli: {
        for (final cli in cliItems)
          cli: providerCubit.state.providersFor(cli).toList(growable: false),
      },
      cliItems: cliItems,
      catalogLoads: _cascadeCatalog,
    );
    return buildComposeModelCascadeMenuSpecs(
      presets: presetsByRecentUse(presets),
      selectedPresetId: _selectedPresetId,
      emptyHintLabel: l10n.workspace.cliPresetsEmptyHint,
      emptyProvidersLabel: l10n.compose.cascadeNoProviders,
      presetsLabel: l10n.compose.cascadePresets,
      defaultEffortLabel: l10n.compose.cascadeDefaultEffort,
      customModelIdLabel: l10n.compose.cascadeCustomModelId,
      noModelsLabel: l10n.compose.cascadeNoModels,
      modelsLoadingLabel: l10n.compose.cascadeModelsLoading,
      refreshModelsLabel: l10n.compose.cascadeRefreshModels,
      savePresetLabel: l10n.compose.cascadeSavePreset,
      managePresetsLabel: l10n.workspace.cliAddPresetTitle,
      providerConfigLabel: l10n.workspace.cliProviderConfig,
      cliGroups: groups,
      groupByCli: true,
      catalogLoads: _cascadeCatalog,
      modelLabel: (cli, providerId, modelId) => providerModelLabel(
        registry.capability<ProviderCapability>(cli),
        providerId: providerId,
        modelId: modelId,
      ),
      modelTooltip: (cli, providerId, modelId) => providerModelDescription(
        registry.capability<ProviderCapability>(cli),
        providerId: providerId,
        modelId: modelId,
      ),
      modelCreditLabel: (cli, providerId, modelId) =>
          providerModelCreditMultiplier(
            registry.capability<ProviderCapability>(cli),
            providerId: providerId,
            modelId: modelId,
          ),
      contextWindowLabel: (tokens) =>
          l10n.modelContextWindowShort(tokens: compactTokenCount(tokens)),
      reportedContextWindow: (cli, providerId, modelId) =>
          providerReportedContextWindow(
            registry.capability<ProviderCapability>(cli),
            providerId: providerId,
            modelId: modelId,
          ),
      showEffortLevels: false,
      onModelsOpened: (cli, providerId, config) => refreshComposeCascadeCatalog(
        context,
        cli: cli,
        providerId: providerId,
        provider: config,
      ),
      onRefreshModels: (cli, providerId, config) => refreshComposeCascadeCatalog(
        context,
        cli: cli,
        providerId: providerId,
        provider: config,
        forceRefresh: true,
      ),
    );
  }

  /// Expert / team / session-option submenus folded into the add menu.
  ComposeMoreOptions _moreOptions(
    AppLocalizations l10n,
    List<CliPreset> presets, {
    required TpActionMenuSpec? modeRow,
    required ExpertHubState? hubState,
    required List<TeamProfile> teams,
  }) {
    final tuning = _conversationMode == _LandingConversationMode.simple
        ? _modelTuningMenus(l10n, presets)
        : (rows: const <TpActionMenuSpec>[], loader: null);
    final hasSessionRows = modeRow != null || tuning.rows.isNotEmpty;
    return ComposeMoreOptions(
      menus: [
        ...buildLandingExpertSubmenuSpecs(
          label: l10n.hub.publishKindExpert,
          noneSelectedLabel: l10n.expert.hubNoneSelected,
          browseAllLabel: l10n.expert.hubBrowseAll,
          selectedExpertKey: _selectedExpertKey,
          recentExperts: _recentExperts(hubState),
        ),
        ...buildLandingTeamSubmenuSpecs(
          label: l10n.workspace.chatLandingModeTeam,
          browseAllLabel: l10n.teamHub.browseAll,
          generateLaunchLabel: l10n.team.generateLaunch,
          selectedTeamId: _generateLaunch ? null : _selectedTeamId,
          generateLaunchSelected: _generateLaunch,
          recentTeams: _recentTeams(teams),
        ),
        if (hasSessionRows) ...[
          const TpActionMenuSpec.divider(),
          if (modeRow != null) modeRow,
          ...tuning.rows,
        ],
      ],
      // The agent-option load row sits at the very bottom of the menu.
      trailingMenus: [if (tuning.loader != null) tuning.loader!],
      // Mode / effort / context / security are one "session options" block.
      securityContinuesMenus: hasSessionRows,
      onSelected: _onMoreOptionsSelected,
    );
  }

  void _onMoreOptionsSelected(Object? value) {
    if (value is AcpModePick) {
      setState(() => _selectedAcpMode = value.modeId);
      _persistDraft();
      return;
    }
    if (value is AcpConfigPick) {
      // The agent's `mode` row is a control, not a transport: once the agent
      // advertises `sessionModeState` the runtime drops the config-option
      // twin, so the pick must ride `session/set_mode` instead.
      if (_isLandingModePick(value.optionId)) {
        setState(() => _selectedAcpMode = value.value);
        _persistDraft();
        return;
      }
      setState(() {
        _selectedAcpConfig = {
          ..._selectedAcpConfig,
          value.optionId: value.value,
        };
      });
      _persistDraft();
      return;
    }
    if (value is AcpConfigTogglePick) {
      setState(() {
        _selectedAcpConfig = {
          ..._selectedAcpConfig,
          value.optionId: value.value ? 'true' : 'false',
        };
      });
      _persistDraft();
      return;
    }
    if (value is LandingExpertPick) {
      _onExpertChipSelected(value.value);
      return;
    }
    if (value is LandingTeamPick) {
      _onTeamChipSelected(value.value);
      return;
    }
    if (value is CascadeContextWindowPick) {
      unawaited(applyComposeContextWindowPick(context, request: value));
      return;
    }
    if (value is CascadeContextWindowEditRequest) {
      unawaited(showComposeContextWindowEditor(context, request: value));
      return;
    }
    final tuple = decodeComposeCascadeValue(value);
    if (tuple != null) unawaited(_applyCascadeLaunch(tuple));
  }

  CliPreset? _selectedPreset(List<CliPreset> presets) => _selectedPresetId == null
      ? null
      : presets.where((p) => p.id == _selectedPresetId).firstOrNull;

  /// Provider the launch will use.
  ///
  /// A preset carries provider/model, but only the cascade copy sets the
  /// explicit fields: resolve through the preset or the tuning rows (and the
  /// agent's config options) would vanish on every preset landing.
  String _landingProviderId(List<CliPreset> presets) {
    final explicit = _selectedProvider?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    return _selectedPreset(presets)?.provider.trim() ?? '';
  }

  String _landingModelId(List<CliPreset> presets) {
    final explicit = _selectedModel?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    return _selectedPreset(presets)?.model.trim() ?? '';
  }

  AppProviderConfig? _providerConfig(AgentId cli, String providerId) => context
      .read<AppProviderCubit>()
      .state
      .providersFor(cli)
      .where((p) => p.id == providerId)
      .firstOrNull;

  /// The agent's `mode` config option, when it publishes one.
  AcpConfigOptionDescriptor? _landingModeOption(
    AgentId? cli,
    List<CliPreset> presets,
  ) => _cachedProbeSnapshot(cli, presets)?.modeOption;

  bool _isLandingModePick(String optionId) {
    final presets = context.read<CliPresetsCubit>().state.presets;
    final cli = _cliForDraft(presets: presets, selectedTeam: null);
    return _landingModeOption(cli, presets)?.id == optionId;
  }

  /// The agent's cached `session/new` answer, or null when unknown.
  ///
  /// Reads the cache only (never kicks a probe), so the menu and the launch
  /// value assembly agree on the same answer.
  AcpProbeSnapshot? _cachedProbeSnapshot(
    AgentId? cli,
    List<CliPreset> presets,
  ) {
    if (cli == null) return null;
    final providerId = _landingProviderId(presets);
    if (providerId.isEmpty) return null;
    return _acpProbe.cached(cli: cli, providerId: providerId);
  }

  /// The modes landing offers, in the agent's reported order.
  ///
  /// The agent's `modes.availableModes` decides *which* modes exist; the
  /// package's [AcpModeCatalogCapability] only supplies their names, hints and
  /// the full-access gate. When the probe has not answered (the usual
  /// "not signed in yet" case) the package's declared adapter vocabulary is
  /// shown as a preview; attach drops a mode the agent never advertises, so a
  /// stale preview can never change the running seat.
  List<AcpModeDescriptor> _landingModeChoices(
    AgentId? cli,
    AcpProbeSnapshot? snapshot,
  ) {
    if (cli == null) return const [];
    final declared =
        _registry.capability<AcpModeCatalogCapability>(cli)?.declaredModes ??
        const <AcpModeDescriptor>[];
    final ids = snapshot?.modeIds ?? const <String>[];
    if (ids.isEmpty) {
      return visibleDeclaredModes(declared, fullAccess: _landingFullAccess);
    }
    return advertisedAcpModes(
      declared: declared,
      ids: ids,
      fullAccess: _landingFullAccess,
    );
  }

  /// The one mode control, rendered as a "more options" row.
  ///
  /// A `mode` config option (CodeBuddy / opencode) carries its own names; the
  /// `modes` channel (Claude / Qoder) borrows the package's names. Either way
  /// the pick rides `session/set_mode`, so this is the only mode control on the
  /// compose surface — no chip, no separate security submenu.
  TpActionMenuSpec? _landingModeMenuRow(
    AppLocalizations l10n,
    AgentId? cli,
    AcpProbeSnapshot? snapshot,
  ) {
    if (cli == null) return null;
    // PTY launches have no session modes; the row is ACP-only.
    if (!willLaunchAcp(
      executionCapabilities: _registry.executionCapabilities,
      cli: cli,
      requested: readAcpDefault(context, cli),
      targetId: _homeTargetForLaunch().id,
    )) {
      return null;
    }
    final modeOption = snapshot?.modeOption;
    if (modeOption != null) {
      final option = acpConfigOptionFromDescriptor(
        modeOption,
        pendingValue: _launchAcpValue(modeOption),
        fullAccess: _landingFullAccess,
      );
      return buildAcpConfigSubmenu(
        option: option,
        label: acpConfigOptionName(
          l10n,
          id: modeOption.id,
          fallback: modeOption.name,
          category: option.category,
          nameKey: modeOption.nameKey,
        ),
        choiceLabel: (choice) => acpConfigChoiceName(
          l10n,
          id: modeOption.id,
          value: choice.value,
          fallback: choice.name,
          category: option.category,
          nameKey: modeOption.choiceNameKeys[choice.value],
        ),
        onLabel: l10n.acp.configOn,
        offLabel: l10n.acp.configOff,
        icon: modeOption.icon ?? Icons.shield_outlined,
      );
    }
    final modes = _landingModeChoices(cli, snapshot);
    if (modes.length < 2) return null;
    final current = _currentAcpMode(cli, modes);
    final currentId = _selectedAcpMode ?? current?.id;
    return TpActionMenuSpec.submenu(
      label: l10n.acp.modeLabel,
      icon: Icons.shield_outlined,
      trailingSubtitle: current == null
          ? null
          : l10n.translationText(current.nameKey),
      children: [
        for (final mode in modes)
          TpActionMenuSpec.item(
            value: AcpModePick(mode.id),
            label: l10n.translationText(mode.nameKey),
            tooltip: mode.descriptionKey == null
                ? null
                : l10n.translationText(mode.descriptionKey!),
            selected: mode.id == currentId,
          ),
      ],
    );
  }

  /// Whether the launch may pre-apply a permission-granting default.
  bool get _landingFullAccess =>
      readAcpPermissionDefault(context) == LaunchSecurityPolicy.fullAccess;

  /// The value the launch sends for [descriptor]: the operator's pick, else
  /// the package default the launch policy allows.
  ///
  /// The menu reads the same value, so a row marks what the launch will
  /// actually apply instead of a default the policy withholds.
  String? _launchAcpValue(AcpConfigOptionDescriptor descriptor) {
    final isMode =
        acpConfigCategoryOf(descriptor.category) == AcpConfigCategory.mode;
    final picked = isMode
        ? _selectedAcpMode
        : _selectedAcpConfig[descriptor.id];
    return picked ??
        visibleAcpDefaultValue(
          descriptor.category,
          descriptor.defaultValue,
          fullAccess: _landingFullAccess,
        );
  }

  /// Values the launch sends: the package defaults, overridden by the picks.
  ///
  /// Seeding the defaults here (instead of only in the menu) is what makes a
  /// fresh session start from them without the operator opening the menu. The
  /// `mode` option is excluded: [_launchAcpMode] carries it through
  /// `session/set_mode` instead.
  Map<String, String> _launchAcpConfig(AgentId? cli, List<CliPreset> presets) {
    final snapshot = _cachedProbeSnapshot(cli, presets);
    final modeId = snapshot?.modeOption?.id;
    final defaults = <String, String>{};
    for (final descriptor in snapshot?.configOptions ?? const []) {
      if (acpConfigCategoryOf(descriptor.category) == AcpConfigCategory.mode) {
        continue;
      }
      final value = visibleAcpDefaultValue(
        descriptor.category,
        descriptor.defaultValue,
        fullAccess: _landingFullAccess,
      );
      if (value != null) defaults[descriptor.id] = value;
    }
    return {
      ...defaults,
      for (final entry in _selectedAcpConfig.entries)
        if (entry.key != modeId) entry.key: entry.value,
    };
  }

  /// The mode the launch applies through `session/set_mode`.
  ///
  /// A `mode` config option is the landing control, but its pick still rides
  /// this channel: the runtime drops the config-option twin once the agent
  /// advertises `sessionModeState`, so a config pick would never be applied.
  String? _launchAcpMode(AgentId? cli, List<CliPreset> presets) {
    final snapshot = _cachedProbeSnapshot(cli, presets);
    final modeOption = snapshot?.modeOption;
    if (modeOption == null) {
      return _pickedAcpMode(_landingModeChoices(cli, snapshot));
    }
    final picked = _launchAcpValue(modeOption);
    if (picked == null) return null;
    return modeOption.choices.any((choice) => choice.value == picked)
        ? picked
        : null;
  }

  /// Effort / context-window submenus for Simple mode, plus the agent-option
  /// load row.
  ///
  /// The agent's own rows are always appended. The package effort table is the
  /// CLI's `effortLevel` / `reasoningEffort` vocabulary, materialized into the
  /// session home, so it is a real control; it is only dropped when the agent
  /// advertises its own `thought_level` option. The context-window row appears
  /// only for CLIs that consume the provider's per-model `contextWindow` key.
  /// The loader is returned separately so the toolbar can place it after the
  /// security submenu.
  ({List<TpActionMenuSpec> rows, TpActionMenuSpec? loader}) _modelTuningMenus(
    AppLocalizations l10n,
    List<CliPreset> presets,
  ) {
    final cli = _cliForDraft(presets: presets, selectedTeam: null);
    if (cli == null) return (rows: const [], loader: null);
    final providerId = _landingProviderId(presets);
    if (providerId.isEmpty) return (rows: const [], loader: null);
    final capability = AgentCatalogScope.of(
      context,
    ).capability<ProviderCapability>(cli);
    final provider = _providerConfig(cli, providerId);
    if (capability == null || provider == null) {
      return (rows: const [], loader: null);
    }

    final acp = _probeLandingAcpConfig(
      cli: cli,
      providerId: providerId,
      provider: provider,
    );
    final loader = acp.probeable
        ? _acpConfigLoaderRow(
            l10n: l10n,
            loading: acp.pending,
            onLoad: () => _reloadLandingAcpConfig(
              cli: cli,
              providerId: providerId,
              provider: provider,
            ),
          )
        : null;
    // The `mode` option is rendered by [_landingModeMenuRow], so it is skipped
    // here; every other agent row stacks on the app-owned tuning rows.
    final agentRows = _declaredAcpConfigRows(
      l10n: l10n,
      declared: acp.configOptions,
    );
    final agentOwnsEffort = acp.configOptions.any(
      (d) => acpConfigCategoryOf(d.category) == AcpConfigCategory.thoughtLevel,
    );
    final supportsWindow = providerSupportsContextWindowOverride(capability);

    final model = _landingModelId(presets);
    final rows = <TpActionMenuSpec>[];
    if (model.isNotEmpty) {
      var configModelId = model;
      if (configModelId.contains('/') &&
          !capability.isApplicable(model: configModelId)) {
        configModelId = configModelId.split('/').last;
      }
      final efforts = capability.isApplicable(model: configModelId)
          ? capability.effortCandidates(model: configModelId, provider: provider)
          : const <String>[];
      if (efforts.isNotEmpty && !agentOwnsEffort) {
        rows.add(
          TpActionMenuSpec.submenu(
            label: l10n.modelEffortLabel,
            icon: Icons.speed_rounded,
            children: buildComposeEffortSpecs(
              cli: cli,
              providerId: providerId,
              modelId: model,
              efforts: efforts,
              selectedEffort: _selectedEffort ?? '',
              defaultLabel: l10n.compose.cascadeDefaultEffort,
            ),
          ),
        );
      }
      if (supportsWindow) {
        rows.add(
          TpActionMenuSpec.submenu(
            label: l10n.modelContextWindowEdit,
            icon: Icons.data_usage_rounded,
            children: buildComposeContextWindowSpecs(
              cli: cli,
              providerId: providerId,
              modelId: configModelId,
              currentWindow: resolveModelContextWindow(
                provider,
                model: configModelId,
                entryId: configModelId,
              ),
              defaultLabel: l10n.modelContextWindowDefault,
              customLabel: l10n.modelContextWindowCustom,
              formatTokens: compactTokenCount,
            ),
          ),
        );
      }
    }
    return (rows: [...rows, ...agentRows], loader: loader);
  }

  /// What landing knows about the agent's own session config options.
  _LandingAcpConfig _probeLandingAcpConfig({
    required AgentId cli,
    required String providerId,
    required AppProviderConfig provider,
  }) {
    if (!willLaunchAcp(
      executionCapabilities: _registry.executionCapabilities,
      cli: cli,
      requested: readAcpDefault(context, cli),
      targetId: _homeTargetForLaunch().id,
    )) {
      return const _LandingAcpConfig.none();
    }
    final snapshot = _acpProbe.cached(cli: cli, providerId: providerId);
    final key = '${cli.value}|$providerId';
    if (snapshot != null) {
      final withDefaults = _withPackageHints(cli, providerId, snapshot);
      final optionIds = withDefaults.configOptions.map((d) => d.id).join(',');
      final modeIds = withDefaults.modeIds.join(',');
      if (_configRowsLogged[key] != withDefaults.configOptions.length) {
        _configRowsLogged[key] = withDefaults.configOptions.length;
        appLogger.d('[acp-config] $key options=$optionIds modes=$modeIds');
      }
      return _LandingAcpConfig(snapshot: withDefaults, probeable: true);
    }
    // Kick once on landing so the package defaults (bypass permissions, deep
    // thinking) apply without opening the menu. A failure leaves the row as a
    // manual "load" action instead of an endless spinner.
    if (!_configProbeKicked.contains(key)) {
      _configProbeKicked.add(key);
      _kickLandingAcpConfig(
        cli: cli,
        providerId: providerId,
        provider: provider,
      );
    }
    return _LandingAcpConfig(
      pending: !_configProbeSettled.contains(key),
      probeable: true,
    );
  }

  /// Fills [AcpConfigOptionDescriptor.defaultValue] from the package preference
  /// table and overlays the package's localization keys.
  ///
  /// A probed descriptor only carries the agent's current value and English
  /// labels; the package's `preferredAcpValues` is what the attach step will
  /// actually apply, and its catalog owns the localized names for the options
  /// (and choices) it understands. Mirroring both here keeps the menu's
  /// selected row, its copy and the launched value in sync.
  AcpProbeSnapshot _withPackageHints(
    AgentId cli,
    String providerId,
    AcpProbeSnapshot snapshot,
  ) {
    final preferred =
        _registry
            .capability<AcpPreferenceDefaultsCapability>(cli)
            ?.preferredAcpValues ??
        const <String, String>{};
    final declared =
        _registry
            .capability<AcpConfigOptionCatalogCapability>(cli)
            ?.declaredConfigOptions(providerId) ??
        const <AcpConfigOptionDescriptor>[];
    final declaredById = {for (final option in declared) option.id: option};
    var changed = false;
    final options = <AcpConfigOptionDescriptor>[];
    for (final option in snapshot.configOptions) {
      final hint = declaredById[option.id];
      var next = option;
      if (hint != null &&
          (hint.nameKey != null || hint.choiceNameKeys.isNotEmpty)) {
        next = next.copyWith(
          nameKey: hint.nameKey,
          choiceNameKeys: hint.choiceNameKeys,
        );
      }
      next = _withPackageDefault(next, preferred);
      if (!identical(next, option)) changed = true;
      options.add(next);
    }
    return changed
        ? AcpProbeSnapshot(
            configOptions: options,
            modeIds: snapshot.modeIds,
            currentModeId: snapshot.currentModeId,
          )
        : snapshot;
  }

  AcpConfigOptionDescriptor _withPackageDefault(
    AcpConfigOptionDescriptor option,
    Map<String, String> preferred,
  ) {
    if (option.defaultValue != null) return option;
    final value = preferred[acpConfigCategoryOf(option.category).wireName];
    if (value == null) return option;
    final valid = option.isBoolean
        ? value == 'true' || value == 'false'
        : option.choices.any((choice) => choice.value == value);
    return valid ? option.copyWith(defaultValue: value) : option;
  }

  /// Runs the probe for [cli] / [providerId], keeping the menu's spinner live.
  ///
  /// A package that already probes for its model catalog (CodeBuddy) fills the
  /// same answer as a side effect; only everyone else needs the generic
  /// handshake, so the probe never runs twice for one agent.
  void _kickLandingAcpConfig({
    required AgentId cli,
    required String providerId,
    required AppProviderConfig provider,
    bool forceRefresh = false,
  }) {
    final key = '${cli.value}|$providerId';
    final suppliesCatalog =
        _registry.capability<AcpConfigOptionCatalogCapability>(cli) != null;
    appLogger.d('[acp-config] probe kick $key');
    final probe = suppliesCatalog
        ? refreshComposeCascadeCatalog(
            context,
            cli: cli,
            providerId: providerId,
            provider: provider,
            forceRefresh: forceRefresh,
          )
        : _acpProbe.ensureLoaded(
            cli: cli,
            providerId: providerId,
            executable: _resolveCliExecutable(cli),
            forceRefresh: forceRefresh,
          );
    unawaited(
      probe.whenComplete(() {
        final after = _acpProbe.cached(cli: cli, providerId: providerId);
        appLogger.d(
          '[acp-config] probe done $key -> '
          '${after == null ? 'still unknown' : '${after.configOptions.length} options, '
                '${after.modeIds.length} modes'}',
        );
        if (!mounted) return;
        setState(() => _configProbeSettled.add(key));
      }),
    );
  }

  /// Manual (re)load from the menu: clears the settled mark so the row spins
  /// again, then forces a fresh handshake.
  void _reloadLandingAcpConfig({
    required AgentId cli,
    required String providerId,
    required AppProviderConfig provider,
  }) {
    final key = '${cli.value}|$providerId';
    _configProbeKicked.add(key);
    setState(() => _configProbeSettled.remove(key));
    _kickLandingAcpConfig(
      cli: cli,
      providerId: providerId,
      provider: provider,
      forceRefresh: true,
    );
  }

  /// Executable the user selected for [cli], when the preferences cubit is up.
  String? _resolveCliExecutable(AgentId cli) {
    try {
      return context.read<SessionPreferencesCubit>().resolveExecutable(cli);
    } on ProviderNotFoundException {
      return null;
    }
  }

  /// Agent-declared session config options for the landing menu.
  List<TpActionMenuSpec> _declaredAcpConfigRows({
    required AppLocalizations l10n,
    required List<AcpConfigOptionDescriptor> declared,
  }) {
    return [
      for (final descriptor in declared)
        // The mode option is its own row ([_landingModeMenuRow]); rendering it
        // here too would duplicate the control.
        if (acpConfigCategoryOf(descriptor.category) != AcpConfigCategory.mode)
          if (buildAcpConfigSubmenu(
                option: acpConfigOptionFromDescriptor(
                  descriptor,
                  pendingValue: _launchAcpValue(descriptor),
                  fullAccess: _landingFullAccess,
                ),
                label: acpConfigOptionName(
                  l10n,
                  id: descriptor.id,
                  fallback: descriptor.name,
                  category: acpConfigCategoryOf(descriptor.category),
                  nameKey: descriptor.nameKey,
                ),
                choiceLabel: (choice) => acpConfigChoiceName(
                  l10n,
                  id: descriptor.id,
                  value: choice.value,
                  fallback: choice.name,
                  category: acpConfigCategoryOf(descriptor.category),
                  nameKey: descriptor.choiceNameKeys[choice.value],
                ),
                onLabel: l10n.acp.configOn,
                offLabel: l10n.acp.configOff,
                icon:
                    descriptor.icon ??
                    acpConfigOptionIcon(
                      acpConfigCategoryOf(descriptor.category),
                    ),
              )
              case final submenu?)
            submenu,
    ];
  }

  /// Action row that runs the session-option probe.
  ///
  /// Mirrors the model menu's refresh row: idle says "Load session options",
  /// a running probe swaps the label and spins the trailing chip. Failures
  /// leave it tappable so the operator can retry after signing in.
  TpActionMenuSpec _acpConfigLoaderRow({
    required AppLocalizations l10n,
    required bool loading,
    required VoidCallback onLoad,
  }) => TpActionMenuSpec.item(
    label: loading ? l10n.acp.configLoading : l10n.acp.configLoad,
    closeOnTap: false,
    enabled: !loading,
    trailing: ComposeCascadeRefreshChip(loading: loading),
    onAction: onLoad,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final spacing = context.tpSpacing;
    final launchWorkspace = context.select<ChatCubit, Workspace>(
      (c) => c.state.workspaces.firstWhere(
        (w) => w.workspaceId == widget.workspace.workspaceId,
        orElse: () => widget.workspace,
      ),
    );
    final presets = context.select((CliPresetsCubit c) => c.state.presets);
    // Local CLI/ACP knowledge lives in SessionPreferencesCubit (user paths +
    // startup discovery + ACP defaults). Rebuild when any of it changes so the
    // local launch gate reflects settings/installs without a restart.
    context.select<
      SessionPreferencesCubit,
      (int, Map<String, String>, Map<String, String>, Map<String, bool>)
    >(
      (c) => (
        c.state.locatedExecutablesRevision,
        c.state.preferences.cliExecutablePaths,
        c.state.preferences.acpAdapterPaths,
        c.state.preferences.personalAcpDefaults,
      ),
    );
    final identities = context.select(
      (LaunchProfileCubit c) => c.state.identities,
    );
    final teams = identities.whereType<TeamProfile>().toList(growable: false);
    final skills = context.select((SkillCubit c) => c.state.installed);
    final plugins = context.select((PluginCubit c) => c.state.installed);
    final hubState = _expertHubState(context);
    final slashBundle = _slashBundleForDraft(_currentDraft(), teams, hubState);
    final isSimple = _conversationMode == _LandingConversationMode.simple;
    final worktreeState = _worktreeState(context);
    final projectResolver = _projectResolver();
    final selectedProjectPath = projectResolver.resolveSelectedProjectPath();
    final projectLabel = projectResolver.labelFor(selectedProjectPath);
    final worktreeResolver = _worktreeResolver(worktreeState);
    final selectedWorktreePath = worktreeResolver.resolveSelectedWorktreePath();
    final worktreeLabel = worktreeResolver.labelFor(selectedWorktreePath);
    final selectedTeam = _conversationMode == _LandingConversationMode.team
        ? _selectedTeamProfile(teams)
        : null;
    final cli = _cliForDraft(presets: presets, selectedTeam: selectedTeam);
    final registry = AgentCatalogScope.of(context);
    // Probe the agent's own session options once per build so the mode row,
    // the security submenu and the tuning rows all read the same answer.
    // Team launches keep the stamped-member security control instead.
    final landingProviderId = _landingProviderId(presets);
    final landingProvider = !isSimple || cli == null || landingProviderId.isEmpty
        ? null
        : _providerConfig(cli, landingProviderId);
    final landingAcpConfig = landingProvider == null
        ? const _LandingAcpConfig.none()
        : _probeLandingAcpConfig(
            cli: cli!,
            providerId: landingProviderId,
            provider: landingProvider,
          );
    final skillSyntax = cli == null
        ? null
        : registry.capability<SkillCapability>(cli);
    final nativeCommands = cli == null
        ? const <NativeCommand>[]
        : registry.capability<NativeCommandCapability>(cli)?.commands ??
              const <NativeCommand>[];
    final launchWarningBlock = _resolveLaunchWarningBlock(selectedTeam);
    // Local binaries are in-memory knowledge, so evaluate them every build
    // instead of caching in [_launchWarningBlock] (which is IO-backed/async).
    final localCliBlock = _generateLaunch
        ? null
        : _launchGate.localBlock(
            workspace: launchWorkspace,
            draft: _currentDraft(),
            team: selectedTeam,
            globalPresets: presets,
          );
    final effectiveWarningBlock = localCliBlock ?? launchWarningBlock;
    final remoteCliReadiness = context.read<ChatCubit>().remoteCliReadiness;
    final remoteCliMissing = launchWarningBlock is RemoteCliMissingLaunchBlock
        ? launchWarningBlock.missing
        : null;
    // The agent's own mode list is the single mode control for a personal
    // launch: it lives in the add menu, not as a chip on the compose bar, and
    // it replaces the two-value security submenu (the agent's modes already
    // say when it asks). Team launches apply modes per member, so the stamped
    // Ask / Full access control stays in charge there.
    final modeRow = isSimple
        ? _landingModeMenuRow(l10n, cli, landingAcpConfig.snapshot)
        : null;
    final ownsMode = modeRow != null;
    final moreOptions = _moreOptions(
      l10n,
      presets,
      modeRow: modeRow,
      hubState: hubState,
      teams: teams,
    );

    WorkspaceComposeCard buildCard(BuildContext context) =>
        WorkspaceComposeCard(
      controller: _controller,
      clip: _clip,
      focusNode: _focusNode,
      hint: l10n.workspace.chatLandingInputHint,
      isSubmitting: _isSubmitting,
      canSubmit: _canSubmit && localCliBlock == null,
      onSubmit: _submit,
      onChanged: (_) {},
      chrome: UnboundComposeChrome(
        permissionControl: ownsMode
            ? null
            : landingAcpPermissionControl(
                context: context,
                isPersonal: isSimple,
                launchCli: cli,
                l10n: l10n,
                selectedTeam: selectedTeam,
                workspace: launchWorkspace,
                targetId: _homeTargetForLaunch().id,
                presets: presets,
              ),
        autoChipLabel: isSimple
            ? _autoChipLabel(context, l10n, presets: presets)
            : null,
        autoChipLeading: isSimple
            ? _autoChipLeading(context, presets: presets)
            : null,
        autoChipSpecs: isSimple
            ? _autoChipSpecs(l10n, presets: presets)
            : const [],
        moreOptions: moreOptions,
        securityModeLabel: l10n.securityMode,
        selectionTag: _selectionTag(l10n, hubState, selectedTeam),
        onAutoChipSelected: (value) async {
          if (value == ComposeModelPresetChipAction.manage) {
            _openPresetsManageDialog();
            return;
          }
          if (value == ComposeModelPresetChipAction.configureProviders) {
            openCliPresetProviderConfig(context, cli: cli ?? kDefaultAgentId);
            return;
          }
          final tuple = decodeComposeCascadeValue(value);
          if (tuple != null) {
            await _applyCascadeLaunch(tuple);
            return;
          }
          if (value is CascadeCustomModelRequest) {
            await _applyCustomModelId(request: value);
            return;
          }
          if (value is CascadeContextWindowEditRequest) {
            await showComposeContextWindowEditor(context, request: value);
            return;
          }
          if (value == ComposeModelPresetChipAction.savePreset) {
            _openSaveAsPresetDialog();
            return;
          }
          if (value is! String || value.isEmpty) return;
          _selectPreset(value);
        },
        teamSettingsTooltip: _generateLaunch
            ? l10n.team.generateOpenSettings
            : (selectedTeam != null ? l10n.team.settings : null),
        onTeamSettings: _generateLaunch
            ? () => unawaited(_openGenerateSettings())
            : (selectedTeam != null
                  ? () => unawaited(_openTeamSettings(teams))
                  : null),
        showTeamSettingsAttention:
            !_generateLaunch &&
            selectedTeam != null &&
            landingTeamSettingsNeedsAttention(
              workspace: launchWorkspace,
              team: selectedTeam,
            ),
      ),
      dropTarget: _composeDropIngestor(),
      attachTooltip: l10n.workspace.chatLandingAttach,
      voiceTooltip: l10n.workspace.chatLandingVoice,
      voiceCancelTooltip: l10n.workspace.chatLandingVoiceCancel,
      voiceStopTooltip: l10n.workspace.chatLandingVoiceStop,
      isVoiceListening: _voiceListening,
      voiceElapsed: _voiceElapsed,
      voiceSoundLevel: _voiceSoundLevel,
      onAttach: () => unawaited(_attachFiles()),
      onVoice: () => unawaited(_toggleVoice()),
      onVoiceCancel: () => unawaited(_cancelVoice()),
      onVoiceStop: () => unawaited(_stopVoice()),
      onPasteImage: _pasteComposeImage,
      workspaceRoot: _activeLaunchDirectory(),
      skills: skills,
      plugins: plugins,
      slashBundle: slashBundle,
      skillSyntax: skillSyntax,
      nativeCommands: nativeCommands,
      onOpenAtFile: (path) {
        unawaited(
          context.read<WorkbenchEditorOpener>().openFile(
            widget.workspace.workspaceId,
            path,
            preview: true,
            fs: filesystemForComposeAtFileOpen(
              path,
              workspaceFilesystem: _homeStorage.fs,
            ),
          ),
        );
      },
      deferFieldMount: widget.deferFieldMount,
      submitBlockedTooltip:
              effectiveWarningBlock != null &&
                  _controller.text.trim().isNotEmpty
          ? landingLaunchBlockMessage(
              l10n,
              effectiveWarningBlock,
              registry: registry,
            )
          : null,
    );

    final cascadeCatalog = _cascadeCatalog;
    final composeCard =
        _conversationMode == _LandingConversationMode.simple &&
            cascadeCatalog != null
        ? ListenableBuilder(
            listenable: cascadeCatalog,
            builder: (context, _) => buildCard(context),
          )
        : buildCard(context);

    final showRemotePanel =
        remoteCliMissing != null &&
        remoteCliMissing.isNotEmpty &&
        remoteCliReadiness != null;

    Widget composeSection = composeCard;
    if (showRemotePanel || localCliBlock != null) {
      composeSection = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          composeCard,
          if (showRemotePanel)
            RemoteCliMachineReadinessPanel(
              fixedRequirements: remoteCliMissing,
              selectableTargets: _runtimeTargets,
              readiness: remoteCliReadiness,
              onReadinessChanged: _scheduleTeamLaunchReadinessCheck,
            ),
          if (localCliBlock != null)
            LocalCliReadinessBanner(missing: localCliBlock.missing),
        ],
      );
    }

    final body = widget.showLocationHeader
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              WorkspaceLandingHeaderRow(
                projectLabel: projectLabel,
                projectHintWhenEmpty: l10n.workspace.chatLandingSelectProject,
                projectMenuSpecs: projectResolver.menuSpecs(
                  selectedProjectPath,
                ),
                onProjectSelected: (value) => unawaited(_selectProject(value)),
                showWorktreeSelector: worktreeResolver.showsWorktreeSelector,
                worktreeLabel:
                    worktreeResolver.showsWorktreeSelector &&
                        _autoCreateWorktree
                    ? l10n.workspace.chatLandingAutoCreateWorktree
                    : worktreeLabel,
                worktreeHintWhenEmpty: l10n.workspace.chatLandingSelectWorktree,
                worktreeMenuSpecs: worktreeResolver.showsWorktreeSelector
                    ? landingAutoWorktreeMenuSpecs(
                        armed: _autoCreateWorktree,
                        autoCreateLabel:
                            l10n.workspace.chatLandingAutoCreateWorktree,
                        worktreeSpecs: worktreeResolver.menuSpecs(
                          _autoCreateWorktree ? '' : selectedWorktreePath,
                        ),
                      )
                    : worktreeResolver.menuSpecs(selectedWorktreePath),
                onWorktreeSelected: _selectWorktree,
              ),
              SizedBox(height: spacing.sm),
              composeSection,
            ],
          )
        : composeSection;

    return BlocListener<LaunchProfileCubit, LaunchProfileState>(
      listenWhen: (previous, current) {
        final id = _selectedTeamId?.trim() ?? '';
        if (id.isEmpty) return false;
        TeamProfile? teamIn(List<TeamProfile> teams) =>
            teams.where((t) => t.id == id).firstOrNull;
        return teamIn(previous.teams) != teamIn(current.teams);
      },
      listener: (context, state) => _scheduleTeamLaunchReadinessCheck(),
      child: BlocListener<WorktreeCubit, WorktreeState>(
        listenWhen: (previous, current) =>
            previous.currentWorktreePath != current.currentWorktreePath,
        listener: (context, state) => _syncLaunchFromWorktree(state),
        child: body,
      ),
    );
  }
}
