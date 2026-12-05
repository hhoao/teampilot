import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../cubits/automation_cubit.dart';
import '../../cubits/chat_cubit.dart';
import '../../cubits/cli_presets_cubit.dart';
import '../../cubits/launch_profile_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/app_session.dart';
import '../../models/automation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../models/workspace.dart';
import '../../pages/home_workspace/workspace/workspace_landing_selectors.dart';
import '../../services/automation/automation_launch_session_binding.dart';
import '../../services/automation/automation_schedule_calculator.dart';
import '../../services/automation/automation_schedule_defaults.dart';
import '../../services/automation/automation_session_binding_resolver.dart';
import '../../services/cli/preset_resolver.dart';
import '../../widgets/home_storage_scope.dart';
import '../../utils/workspace/landing_draft_resolver.dart';
import '../../utils/workspace/workspace_path_utils.dart';
import 'automation_editor_form_body.dart';
import 'automation_schedule_picker.dart';
import 'automation_session_picker.dart';

enum AutomationEditorKind { scheduledMessage, launchPrompt, runCommand }

AutomationEditorKind kindForAutomation(Automation automation) {
  return switch (automation.action) {
    AutomationAction.scheduledMessage => AutomationEditorKind.scheduledMessage,
    AutomationAction.launchPrompt => AutomationEditorKind.launchPrompt,
    AutomationAction.runCommand => AutomationEditorKind.runCommand,
  };
}

/// Editor for session scheduled messages, workspace launch prompts, or shell
/// command automations.
class AutomationEditorDialog extends StatefulWidget {
  const AutomationEditorDialog({
    this.initial,
    this.kind = AutomationEditorKind.launchPrompt,
    this.workspaceId,
    this.sessionId,
    this.defaultName,
    this.now = DateTime.now,
    super.key,
  });

  final Automation? initial;
  final AutomationEditorKind kind;
  final String? workspaceId;
  final String? sessionId;
  final String? defaultName;
  final DateTime Function() now;

  static Future<Automation?> show(
    BuildContext context, {
    Automation? initial,
    AutomationEditorKind kind = AutomationEditorKind.launchPrompt,
    String? workspaceId,
    String? sessionId,
    String? defaultName,
  }) {
    return showTpDialog<Automation>(
      context: context,
      maxWidth: kind == AutomationEditorKind.scheduledMessage ? 480 : 560,
      builder: (_) => AutomationEditorDialog(
        initial: initial,
        kind: kind,
        workspaceId: workspaceId,
        sessionId: sessionId,
        defaultName: defaultName,
      ),
    );
  }

  @override
  State<AutomationEditorDialog> createState() => _AutomationEditorDialogState();
}

class _AutomationEditorDialogState extends State<AutomationEditorDialog> {
  final _formKey = GlobalKey<TpFormState>();
  final _calculator = AutomationScheduleCalculator();
  late final TextEditingController _nameCtl;
  late final TextEditingController _messageCtl;
  late final TextEditingController _sessionTitleCtl;
  late final TextEditingController _maxRunCountCtl;
  late final TextEditingController _commandCtl = TextEditingController(
    text: widget.initial?.command ?? '',
  );
  late final TextEditingController _timeoutCtl = TextEditingController(
    text: '${widget.initial?.timeoutSeconds ?? 300}',
  );
  late bool _catchUpOnce =
      widget.initial?.catchUpPolicy == AutomationCatchUpPolicy.once;
  String? _commandError;
  late bool _reuseSession;
  late String? _boundSessionId;
  late bool _enabled;
  late AutomationScheduleDraft _schedule;
  late bool _isPersonal;
  String? _presetId;
  String? _teamId;
  String? _expertKey;
  String? _projectFolderPath;
  String? _workingDirectoryPath;
  late String _targetMemberId;
  var _didSeedLaunchFields = false;

  bool get _isScheduledMessage =>
      widget.kind == AutomationEditorKind.scheduledMessage;

  bool get _isRunCommand => widget.kind == AutomationEditorKind.runCommand;

  bool get _isEditing => widget.initial != null;

  /// Whether the automation would still be run-limited after saving.
  ///
  /// For recurring modes this is the legacy check against the run-limit field.
  /// For once/countdown the field is hidden and the implicit limit of 1 is
  /// applied to the runCount the save would store — which resets to 0 when
  /// the user re-arms the schedule by changing its target — so a fired once
  /// automation is not permanently locked disabled.
  bool get _runLimitReached {
    final draft = _schedule;
    if (draft.mode != AutomationScheduleMode.recurring) {
      final resolved = resolveDraftRunAtMs(draft, now: widget.now());
      final changed = _targetChanged(resolved);
      final runCount = changed ? 0 : (widget.initial?.runCount ?? 0);
      return runCount >= 1;
    }
    final runCount = widget.initial?.runCount ?? 0;
    final maxRunRaw = _maxRunCountCtl.text.trim();
    if (maxRunRaw.isEmpty) return false;
    final maxRun = int.tryParse(maxRunRaw);
    if (maxRun == null || maxRun < 1) return false;
    return runCount >= maxRun;
  }

  /// Whether the resolved once/countdown target differs from the persisted
  /// one. Comparing against [Automation.initial]'s stored `runAtMs` (not the
  /// draft's) is what makes conversion count as a change: a recurring origin
  /// has no stored target, so any resolved once target re-arms it and clears
  /// the accumulated runCount.
  ///
  /// Keep in sync with [_resolveScheduleSave] — the switch lock and the save
  /// path must agree on when a schedule re-arms.
  bool _targetChanged(int? resolvedRunAtMs) =>
      resolvedRunAtMs != null && resolvedRunAtMs != widget.initial?.runAtMs;

  TeamProfile? get _selectedTeam {
    final id = _teamId?.trim() ?? '';
    if (id.isEmpty) return null;
    return context
        .read<LaunchProfileCubit>()
        .state
        .teams
        .where((t) => t.id == id)
        .firstOrNull;
  }

  List<AppSession> get _workspaceSessions {
    final workspaceId = widget.initial?.workspaceId ?? widget.workspaceId ?? '';
    return context
        .read<ChatCubit>()
        .state
        .sessions
        .where((s) => s.workspaceId == workspaceId)
        .toList(growable: false);
  }

  AppSession? get _boundSession => _isScheduledMessage
      ? null
      : findBoundSession(_boundSessionId, _workspaceSessions);

  AgentId? get _boundCli =>
      _isScheduledMessage ? null : bindingCliFilter(_boundSession);

  Automation? get _sessionMatchAutomation {
    final initial = widget.initial;
    if (initial == null) return null;
    return initial.copyWith(
      isPersonal: _isPersonal,
      teamId: _teamId,
      clearTeamId: _teamId == null,
    );
  }

  List<AppSession> get _bindableSessions {
    if (_isScheduledMessage) return const <AppSession>[];
    final match = _sessionMatchAutomation;
    if (match == null) return const <AppSession>[];
    return bindableSessionsFor(automation: match, sessions: _workspaceSessions);
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;

    _nameCtl = TextEditingController(
      text: initial?.name ?? widget.defaultName ?? '',
    );
    _messageCtl = TextEditingController(text: initial?.message ?? '');
    _sessionTitleCtl = TextEditingController(text: initial?.sessionTitle ?? '');
    _maxRunCountCtl = TextEditingController(
      text: initial?.maxRunCount?.toString() ?? '',
    );
    _isPersonal = initial?.isPersonal ?? true;
    _presetId = initial?.presetId;
    _teamId = initial?.teamId;
    _expertKey = initial?.expertKey;
    _projectFolderPath = initial?.projectFolderPath;
    _workingDirectoryPath = initial?.workingDirectoryPath;
    _targetMemberId = initial?.targetMemberId ?? 'team-lead';
    _reuseSession = initial?.reuseSession ?? false;
    _boundSessionId = initial?.sessionId;
    _enabled = initial?.enabled ?? true;
    _schedule = initial != null
        ? scheduleDraftFromAutomation(initial)
        : AutomationScheduleDraft.forCreate(
            timezone: resolveDeviceTimezoneIdentifier(),
            now: widget.now(),
          );

    // Command automations carry no launch identity, so there is no landing
    // draft to seed from.
    if (!_isScheduledMessage && !_isRunCommand && initial == null) {
      unawaited(_seedFromLandingDraft());
    }
  }

  Workspace? get _workspace {
    final workspaceId = widget.initial?.workspaceId ?? widget.workspaceId ?? '';
    if (workspaceId.isEmpty) return null;
    return context
        .read<ChatCubit>()
        .state
        .workspaces
        .where((w) => w.workspaceId == workspaceId)
        .firstOrNull;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didSeedLaunchFields || _isScheduledMessage) return;
    _didSeedLaunchFields = true;
    _seedLaunchDefaults();
  }

  Future<void> _seedFromLandingDraft() async {
    final workspaceId = widget.initial?.workspaceId ?? widget.workspaceId ?? '';
    if (workspaceId.isEmpty) return;

    final draft = await resolveLandingDraft(
      workspaceId: workspaceId,
      storage: homeStorageOf(context),
    );
    if (!mounted) return;
    setState(() {
      _isPersonal = draft.isPersonal;
      _presetId = draft.presetId;
      _teamId = draft.teamId;
      _expertKey = draft.expertKey;
      _projectFolderPath = draft.projectFolderPath;
      _workingDirectoryPath = draft.workingDirectoryPath;
    });
    _seedTeamMemberDefault();
    _seedPresetDefault();
    _seedLocationDefaults();
  }

  void _seedLaunchDefaults() {
    if (_isScheduledMessage || _isRunCommand) return;
    if (widget.initial != null) return;
    _seedPresetDefault();
    _seedTeamMemberDefault();
    _seedLocationDefaults();
  }

  void _seedLocationDefaults() {
    if (_isScheduledMessage || _isRunCommand) return;
    final workspace = _workspace;
    if (workspace == null) return;
    final resolver = WorkspaceLandingProjectResolver(
      workspace: workspace,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
      storedProjectPath: _projectFolderPath,
    );
    final project = resolver.resolveSelectedProjectPath().trim();
    if (project.isEmpty) return;
    setState(() {
      if (_projectFolderPath == null || _projectFolderPath!.trim().isEmpty) {
        _projectFolderPath = project;
      }
      if (_workingDirectoryPath == null ||
          _workingDirectoryPath!.trim().isEmpty) {
        _workingDirectoryPath = project;
      }
    });
  }

  String? _resolvedProjectFolderPath(Workspace? workspace) {
    final stored = _projectFolderPath?.trim() ?? '';
    if (stored.isNotEmpty) {
      return normalizeWorkspacePath(
        stored,
        usesPosixPaths: homeStorageOf(context).usesPosixPaths,
      );
    }
    if (workspace == null) return null;
    final resolved = WorkspaceLandingProjectResolver(
      workspace: workspace,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
      storedProjectPath: _projectFolderPath,
    ).resolveSelectedProjectPath().trim();
    if (resolved.isEmpty) return null;
    return normalizeWorkspacePath(
      resolved,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
    );
  }

  String? _resolvedWorkingDirectoryPath(Workspace? workspace) {
    final stored = _workingDirectoryPath?.trim() ?? '';
    if (stored.isNotEmpty) {
      return normalizeWorkspacePath(
        stored,
        usesPosixPaths: homeStorageOf(context).usesPosixPaths,
      );
    }
    return _resolvedProjectFolderPath(workspace);
  }

  /// `runCommand` stores only the explicit picker choice; an empty value means
  /// the workspace main folder and must stay null instead of persisting a
  /// resolved path the user never chose.
  String? _resolvedCommandWorkingDirectory() {
    final stored = _workingDirectoryPath?.trim() ?? '';
    if (stored.isEmpty) return null;
    return normalizeWorkspacePath(
      stored,
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
    );
  }

  void _seedPresetDefault() {
    if (!_isPersonal) return;
    if (_presetId != null && _presetId!.trim().isNotEmpty) return;
    final presets = context.read<CliPresetsCubit>().state.presets;
    if (presets.isEmpty) return;
    setState(() => _presetId = presets.first.id);
  }

  void _seedTeamMemberDefault() {
    if (_isPersonal) return;
    final team =
        _selectedTeam ??
        context.read<LaunchProfileCubit>().state.teams.firstOrNull;
    if (team == null) return;
    if (_teamId == null || _teamId!.trim().isEmpty) {
      setState(() => _teamId = team.id);
    }
    final members = team.members.where((m) => m.isValid).toList();
    if (members.isEmpty) return;
    if (members.any((m) => m.id == _targetMemberId)) return;
    final lead = members.where((m) => m.id == 'team-lead').firstOrNull;
    setState(() => _targetMemberId = lead?.id ?? members.first.id);
  }

  void _onIsPersonalChanged(bool isPersonal) {
    setState(() {
      _isPersonal = isPersonal;
      if (isPersonal) {
        _teamId = null;
      } else {
        _presetId = null;
        _expertKey = null;
        final teams = context.read<LaunchProfileCubit>().state.teams;
        _teamId = teams.firstOrNull?.id;
      }
    });
    if (isPersonal) {
      _seedPresetDefault();
    } else {
      _seedTeamMemberDefault();
    }
  }

  void _onTeamChanged(String? teamId) {
    setState(() {
      _teamId = teamId;
      _targetMemberId = 'team-lead';
    });
    _seedTeamMemberDefault();
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _messageCtl.dispose();
    _sessionTitleCtl.dispose();
    _maxRunCountCtl.dispose();
    _commandCtl.dispose();
    _timeoutCtl.dispose();
    super.dispose();
  }

  /// Schedule fields for the [Automation] constructor, resolved from the draft
  /// mode. Once/countdown collapse to the `once` preset with an implicit run
  /// limit of 1; recurring keeps the preset fields and clears the one-shot
  /// target. A null [runAtMs] in a once/countdown mode means the save must be
  /// aborted (past target — the error is already set on the field).
  ({AutomationSchedulePreset preset, int? runAtMs, int runCount, bool abort})
  _resolveScheduleSave(TpFormState form, AppLocalizations l10n, DateTime now) {
    final draft = _schedule;
    switch (draft.mode) {
      case AutomationScheduleMode.once:
      case AutomationScheduleMode.countdown:
        final runAtMs = resolveDraftRunAtMs(draft, now: now);
        if (runAtMs == null || runAtMs <= now.millisecondsSinceEpoch) {
          // The once time field only exists in these modes, but guard the
          // lookup anyway so a torn-down picker can never throw here.
          form.fields['scheduleOnceTime']?.setError(
            l10n.automations.schedulePastTime,
          );
          return (
            preset: AutomationSchedulePreset.once,
            runAtMs: null,
            runCount: 0,
            abort: true,
          );
        }
        // A changed target re-arms the automation: clear any run count the
        // stored schedule accumulated so it can fire again. Same predicate as
        // the switch lock above — conversion from recurring counts as a change
        // because the persisted automation has no runAtMs to match.
        final changed = _targetChanged(runAtMs);
        return (
          preset: AutomationSchedulePreset.once,
          runAtMs: runAtMs,
          runCount: changed ? 0 : (widget.initial?.runCount ?? 0),
          abort: false,
        );
      case AutomationScheduleMode.recurring:
        return (
          preset: draft.preset,
          runAtMs: null,
          runCount: widget.initial?.runCount ?? 0,
          abort: false,
        );
    }
  }

  Future<void> _onSwitchSession() async {
    final picked = await showAutomationSessionPicker(
      context,
      sessions: _bindableSessions,
      selectedId: _boundSessionId,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _boundSessionId = picked;
      _alignPresetWithSession(picked);
    });
  }

  /// When rebinding to a different CLI, pick that CLI's first preset so the
  /// stored presetId stays valid for the next fresh session.
  void _alignPresetWithSession(String sessionId) {
    if (!_isPersonal) return;
    final target = findBoundSession(
      sessionId,
      context.read<ChatCubit>().state.sessions,
    );
    final targetCli = bindingCliFilter(target);
    if (targetCli == null) return;
    final presets = context.read<CliPresetsCubit>().state.presets;
    final current = presets.where((p) => p.id == _presetId).firstOrNull;
    if (current != null && current.cli == targetCli) return;
    final replacement = presetsForCli(presets, targetCli).firstOrNull;
    if (replacement != null) _presetId = replacement.id;
  }

  void _onUnbindSession() => setState(() => _boundSessionId = null);

  Future<void> _save() async {
    final form = _formKey.currentState;
    if (form == null) return;
    // A previous rejected save may have left a forced field error behind;
    // clear it so this validation reflects the current field values. Both the
    // once-time field (only present for once/countdown rows) and the preset
    // field (only present for personal launch prompts) can carry a forced
    // error, so clear each with a guarded lookup.
    form.fields['scheduleOnceTime']?.setError(null);
    form.fields['presetId']?.setError(null);
    if (!form.validate()) return;

    final name = _nameCtl.text.trim();
    final message = _messageCtl.text.trim();
    final sessionTitle = _isScheduledMessage || _isRunCommand
        ? null
        : _sessionTitleCtl.text.trim();

    final maxRunRaw = _maxRunCountCtl.text.trim();
    int? maxRunCount;
    if (maxRunRaw.isNotEmpty) {
      maxRunCount = int.tryParse(maxRunRaw);
    }

    final now = widget.now();
    final nowMs = now.millisecondsSinceEpoch;
    final l10n = context.l10n;
    final schedule = _resolveScheduleSave(form, l10n, now);
    if (schedule.abort) return;
    if (!_isScheduledMessage &&
        _reuseSession &&
        _isPersonal &&
        _boundSessionId != null) {
      final boundCli = _boundCli;
      final selectedPresetId = _presetId?.trim() ?? '';
      final selected = context
          .read<CliPresetsCubit>()
          .state
          .presets
          .where((p) => p.id == selectedPresetId)
          .firstOrNull;
      if (boundCli != null && selected != null && selected.cli != boundCli) {
        form.fields['presetId']?.setError(l10n.automations.presetCliMismatch);
        return;
      }
    }
    final isOnceSchedule = schedule.runAtMs != null;
    if (isOnceSchedule) {
      // Once/countdown always fire exactly once; the run-limit field is
      // hidden for them and its content must not leak into the save.
      maxRunCount = 1;
    }
    final workspaceId = widget.initial?.workspaceId ?? widget.workspaceId ?? '';
    final launchSessionId = _isScheduledMessage
        ? (widget.initial?.sessionId ?? widget.sessionId)
        : (_reuseSession ? _boundSessionId : null);

    final presetId = _presetId?.trim();
    final teamId = _teamId?.trim();
    final expertKey = _expertKey?.trim();
    final workspace = _workspace;
    final projectFolderPath = _resolvedProjectFolderPath(workspace);
    final workingDirectoryPath = _isRunCommand
        ? _resolvedCommandWorkingDirectory()
        : _resolvedWorkingDirectoryPath(workspace);

    // Keep hourMinute parseable for the calculator/summary paths; once/countdown
    // saves carry the time of day of the resolved target (for countdown the
    // drafted `hourMinute` is just the recurring default, not the target).
    String hourMinute = _schedule.hourMinute;
    if (isOnceSchedule && schedule.runAtMs != null) {
      hourMinute = formatHourMinute(
        TimeOfDay.fromDateTime(
          DateTime.fromMillisecondsSinceEpoch(schedule.runAtMs!),
        ),
      );
    }

    final cubit = context.read<AutomationCubit>();

    if (_isRunCommand) {
      final command = _commandCtl.text.trim();
      if (command.isEmpty) {
        setState(
          () => _commandError = context.l10n.automations.commandRequired,
        );
        return;
      }
      if (command.length > 2000) {
        setState(() => _commandError = l10n.automations.commandTooLong);
        return;
      }
      if (_commandError != null) {
        setState(() => _commandError = null);
      }
      final timeout = int.tryParse(_timeoutCtl.text.trim());
      if (timeout == null) {
        setState(() => _commandError = l10n.automations.commandTimeoutInvalid);
        return;
      }
      if (timeout < 30 || timeout > 1800) {
        setState(() => _commandError = l10n.automations.commandTimeoutRange);
        return;
      }
      var automation = Automation(
        id: widget.initial?.id ?? const Uuid().v4(),
        name: name,
        action: AutomationAction.runCommand,
        workspaceId: workspaceId,
        command: command,
        timeoutSeconds: timeout,
        catchUpPolicy: _catchUpOnce
            ? AutomationCatchUpPolicy.once
            : AutomationCatchUpPolicy.none,
        projectFolderPath: projectFolderPath,
        workingDirectoryPath: workingDirectoryPath,
        message: '',
        preset: schedule.preset,
        customCron: isOnceSchedule ? null : _schedule.customCron,
        dayOfWeek: isOnceSchedule ? null : _schedule.dayOfWeek,
        minute: _schedule.minute,
        hourMinute: hourMinute,
        timezone: _schedule.timezone,
        dtstartMs: isOnceSchedule
            ? schedule.runAtMs!
            : (widget.initial?.dtstartMs ?? nowMs),
        runAtMs: schedule.runAtMs,
        enabled: _enabled,
        nextRunAtMs: widget.initial?.nextRunAtMs,
        lastRunAtMs: widget.initial?.lastRunAtMs,
        maxRunCount: maxRunCount,
        runCount: schedule.runCount,
        createdAtMs: widget.initial?.createdAtMs ?? nowMs,
        updatedAtMs: nowMs,
      );
      try {
        automation.validate();
      } on ArgumentError catch (e) {
        // Command and timeout problems belong on the command field, not the
        // name field.
        setState(() => _commandError = e.message?.toString() ?? e.toString());
        return;
      }
      final nextRun = _enabled && !_runLimitReached
          ? _calculator.computeNextRunAtMs(automation, afterMs: nowMs)
          : null;
      final saved = automation.copyWith(
        nextRunAtMs: nextRun,
        clearNextRunAtMs: nextRun == null,
        enabled: _enabled && !_runLimitReached,
      );
      await cubit.save(saved);
      if (!mounted) return;
      Navigator.of(context).pop(saved);
      return;
    }

    var automation = Automation(
      id: widget.initial?.id ?? const Uuid().v4(),
      name: name,
      action: _isScheduledMessage
          ? AutomationAction.scheduledMessage
          : AutomationAction.launchPrompt,
      workspaceId: workspaceId,
      isPersonal: _isPersonal,
      presetId: _isPersonal ? presetId : null,
      teamId: _isPersonal ? null : teamId,
      expertKey: _isPersonal && expertKey != null && expertKey.isNotEmpty
          ? expertKey
          : null,
      projectFolderPath: _isScheduledMessage ? null : projectFolderPath,
      workingDirectoryPath: _isScheduledMessage ? null : workingDirectoryPath,
      sessionId: launchSessionId,
      targetMemberId: _isPersonal ? 'team-lead' : _targetMemberId,
      message: message,
      sessionTitle: sessionTitle == null || sessionTitle.isEmpty
          ? null
          : sessionTitle,
      reuseSession: _isScheduledMessage ? false : _reuseSession,
      preset: schedule.preset,
      customCron: isOnceSchedule ? null : _schedule.customCron,
      dayOfWeek: isOnceSchedule ? null : _schedule.dayOfWeek,
      minute: _schedule.minute,
      hourMinute: hourMinute,
      timezone: _schedule.timezone,
      dtstartMs: isOnceSchedule
          ? schedule.runAtMs!
          : (widget.initial?.dtstartMs ?? nowMs),
      runAtMs: schedule.runAtMs,
      enabled: _enabled,
      nextRunAtMs: widget.initial?.nextRunAtMs,
      lastRunAtMs: widget.initial?.lastRunAtMs,
      maxRunCount: maxRunCount,
      runCount: schedule.runCount,
      createdAtMs: widget.initial?.createdAtMs ?? nowMs,
      updatedAtMs: nowMs,
    );
    automation = AutomationLaunchSessionBinding.stripWhenReuseDisabled(
      automation,
    );

    try {
      automation.validate();
    } on ArgumentError catch (e) {
      form.setFieldError('name', e.message?.toString() ?? e.toString());
      return;
    }

    final nextRun = _enabled && !_runLimitReached
        ? _calculator.computeNextRunAtMs(automation, afterMs: nowMs)
        : null;
    final saved = automation.copyWith(
      nextRunAtMs: nextRun,
      clearNextRunAtMs: nextRun == null,
      enabled: _enabled && !_runLimitReached,
    );

    await cubit.save(saved);
    if (!mounted) return;
    Navigator.of(context).pop(saved);
  }

  String _reuseSessionBoundSubtitle(AppLocalizations l10n) {
    if (!_reuseSession) return l10n.automations.reuseSessionSubtitleOff;
    final bound = _boundSessionId?.trim() ?? '';
    if (bound.isEmpty) return l10n.automations.reuseSessionSubtitlePending;
    return l10n.automations.reuseSessionSubtitleBound(sessionId: bound);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = _isEditing
        ? (_isScheduledMessage
              ? l10n.automations.compactTitle
              : l10n.automations.editTitle)
        : (_isScheduledMessage
              ? l10n.automations.compactTitle
              : l10n.automations.createTitle);

    return TpDialog(
      maxWidth: _isScheduledMessage ? 480 : 560,
      maxHeight: _isScheduledMessage ? 680 : 720,
      child: TpDialogPinnedLayout(
        header: TpDialogHeader(title: title),
        body: TpForm(
          key: _formKey,
          child: AutomationEditorFormBody(
            kind: widget.kind,
            now: widget.now,
            nameController: _nameCtl,
            messageController: _messageCtl,
            sessionTitleController: _sessionTitleCtl,
            maxRunCountController: _maxRunCountCtl,
            commandController: _commandCtl,
            commandError: _commandError,
            onCommandChanged: () {
              if (_commandError != null) {
                setState(() => _commandError = null);
              }
            },
            timeoutController: _timeoutCtl,
            catchUpOnce: _catchUpOnce,
            onCatchUpChanged: (value) => setState(() => _catchUpOnce = value),
            schedule: _schedule,
            onScheduleChanged: (draft) => setState(() => _schedule = draft),
            calculator: _calculator,
            enabled: _enabled,
            onEnabledChanged: (v) => setState(() => _enabled = v),
            runLimitReached: _runLimitReached,
            reuseSession: _reuseSession,
            onReuseSessionChanged: (v) => setState(() {
              _reuseSession = v;
              if (!v) _boundSessionId = null;
            }),
            reuseSessionSubtitle: _reuseSessionBoundSubtitle(l10n),
            boundSessionId: _isScheduledMessage ? null : _boundSessionId,
            boundSession: _boundSession,
            boundCli: _boundCli,
            onSwitchSession: _onSwitchSession,
            onUnbindSession: _onUnbindSession,
            onMaxRunCountChanged: () => setState(() {
              if (_runLimitReached && _enabled) _enabled = false;
            }),
            workspace: _workspace,
            isPersonal: _isPersonal,
            projectFolderPath: _projectFolderPath,
            workingDirectoryPath: _workingDirectoryPath,
            presetId: _presetId,
            teamId: _teamId,
            expertKey: _expertKey,
            targetMemberId: _targetMemberId,
            onIsPersonalChanged: _onIsPersonalChanged,
            onProjectChanged: (v) => setState(() => _projectFolderPath = v),
            onWorktreeChanged: (v) => setState(() => _workingDirectoryPath = v),
            onPresetChanged: (v) => setState(() => _presetId = v),
            onTeamChanged: _onTeamChanged,
            onExpertChanged: (v) => setState(() => _expertKey = v),
            onTargetMemberChanged: (v) => setState(() => _targetMemberId = v),
          ),
        ),
        footer: TpDialogActions(
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.cancel),
            ),
            FilledButton(onPressed: _save, child: Text(l10n.save)),
          ],
        ),
      ),
    );
  }
}
