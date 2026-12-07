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
    final launchCli = isSimple
        ? _cliForDraft(
            presets: context.read<CliPresetsCubit>().state.presets,
            selectedTeam: null,
          )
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
      // override the agent's own configured default mode.
      acpMode: acpLaunch
          ? _pickedAcpMode(
              landingAcpModes(
                registry: _registry,
                cli: launchCli,
                policy: readAcpPermissionDefault(context),
              ),
            )
          : null,
      acpConfig: acpLaunch ? _selectedAcpConfig : const {},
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

  /// The declared mode landing displays: the pick when it is still declared,
  /// else the agent package's first entry (a preview, replaced by the agent's
  /// real `currentModeId` once the session opens).
  AcpModeDescriptor? _currentAcpMode(List<AcpModeDescriptor> modes) {
    if (modes.isEmpty) return null;
    for (final mode in modes) {
      if (mode.id == _selectedAcpMode) return mode;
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

  /// Expert / team / model-tuning submenus folded into the toolbar's add menu.
  ComposeMoreOptions _moreOptions(
    AppLocalizations l10n,
    List<CliPreset> presets, {
    required ExpertHubState? hubState,
    required List<TeamProfile> teams,
  }) {
    final tuning = _conversationMode == _LandingConversationMode.simple
        ? _modelTuningMenus(l10n, presets)
        : const <TpActionMenuSpec>[];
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
        if (tuning.isNotEmpty) ...[
          const TpActionMenuSpec.divider(),
          ...tuning,
        ],
      ],
      onSelected: _onMoreOptionsSelected,
    );
  }

  void _onMoreOptionsSelected(Object? value) {
    if (value is AcpConfigPick) {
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

  /// Effort / context-window submenus for Simple mode.
  List<TpActionMenuSpec> _modelTuningMenus(
    AppLocalizations l10n,
    List<CliPreset> presets,
  ) {
    final cli =
        _selectedCli ?? _cliForDraft(presets: presets, selectedTeam: null);
    final providerId = _selectedProvider?.trim() ?? '';
    final model = _selectedModel?.trim() ?? '';
    if (cli == null || providerId.isEmpty) return const [];
    final registry = AgentCatalogScope.of(context);
    final capability = registry.capability<ProviderCapability>(cli);
    final provider = context
        .read<AppProviderCubit>()
        .state
        .providersFor(cli)
        .where((p) => p.id == providerId)
        .firstOrNull;
    if (capability == null || provider == null) return const [];
    // Session config options the agent described in its probe: independent of
    // the chosen model, so they render even before one is picked.
    final configRows = _declaredAcpConfigRows(
      l10n: l10n,
      cli: cli,
      providerId: providerId,
      provider: provider,
    );
    // No model yet: the effort/context rows have nothing to bind to, but the
    // agent's own options do. The caller adds the separating divider.
    if (model.isEmpty) return configRows;
    var configModelId = model;
    if (configModelId.contains('/') &&
        !capability.isApplicable(model: configModelId)) {
      configModelId = configModelId.split('/').last;
    }
    final efforts = capability.isApplicable(model: configModelId)
        ? capability.effortCandidates(model: configModelId, provider: provider)
        : const <String>[];
    final window = resolveModelContextWindow(
      provider,
      model: configModelId,
      entryId: configModelId,
    );
    return [
        if (efforts.isNotEmpty)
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
        TpActionMenuSpec.submenu(
          label: l10n.modelContextWindowEdit,
          icon: Icons.data_usage_rounded,
          children: buildComposeContextWindowSpecs(
            cli: cli,
            providerId: providerId,
            modelId: configModelId,
            currentWindow: window,
            defaultLabel: l10n.modelContextWindowDefault,
            customLabel: l10n.modelContextWindowCustom,
            formatTokens: compactTokenCount,
          ),
        ),
        if (configRows.isNotEmpty) ...[
          const TpActionMenuSpec.divider(),
          ...configRows,
        ],
    ];
  }

  /// Agent-declared session config options for the landing menu.
  ///
  /// Empty when the launch is not ACP, when the package has no catalog
  /// capability, or when the probe has not run yet. A missing cache kicks one
  /// refresh per `cli|provider`; the menu fills in on the next rebuild.
  List<TpActionMenuSpec> _declaredAcpConfigRows({
    required AppLocalizations l10n,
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
      return const [];
    }
    final catalog = _registry.capability<AcpConfigOptionCatalogCapability>(cli);
    if (catalog == null) return const [];
    final declared = catalog.declaredConfigOptions(providerId);
    if (declared == null) {
      final key = '${cli.value}|$providerId';
      if (_configProbeKicked.add(key)) {
        unawaited(
          refreshComposeCascadeCatalog(
            context,
            cli: cli,
            providerId: providerId,
            provider: provider,
          ),
        );
      }
      return const [];
    }
    return [
      for (final descriptor in declared)
        if (buildAcpConfigSubmenu(
              option: acpConfigOptionFromDescriptor(
                descriptor,
                pendingValue: _selectedAcpConfig[descriptor.id],
              ),
              onLabel: l10n.acp.configOn,
              offLabel: l10n.acp.configOff,
              icon: Icons.tune,
            )
            case final submenu?)
          submenu,
    ];
  }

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
    final moreOptions = _moreOptions(
      l10n,
      presets,
      hubState: hubState,
      teams: teams,
    );
    // PTY launches have no session modes; the chip is ACP-only.
    final acpModes = willLaunchAcp(
      executionCapabilities: _registry.executionCapabilities,
      cli: cli,
      requested: readAcpDefault(context, cli),
      targetId: _homeTargetForLaunch().id,
    )
        ? landingAcpModes(
            registry: _registry,
            cli: cli,
            policy: watchAcpPermissionDefault(context),
          )
        : const <AcpModeDescriptor>[];
    final acpMode = _currentAcpMode(acpModes);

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
        permissionControl: landingAcpPermissionControl(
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
        modeChipLabel: acpMode == null
            ? null
            : l10n.translationText(acpMode.nameKey),
        modeChipSpecs: acpMode == null
            ? null
            : [
                for (final mode in acpModes)
                  TpActionMenuSpec.item(
                    value: AcpModePick(mode.id),
                    label: l10n.translationText(mode.nameKey),
                    trailingSubtitle: mode.descriptionKey == null
                        ? null
                        : l10n.translationText(mode.descriptionKey!),
                    selected: mode.id == _selectedAcpMode,
                  ),
              ],
        onModeSelected: acpModes.length < 2
            ? null
            : (value) {
                if (value is! AcpModePick) return;
                setState(() => _selectedAcpMode = value.modeId);
                _persistDraft();
              },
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
