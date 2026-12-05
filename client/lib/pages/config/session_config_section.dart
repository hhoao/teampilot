import 'dart:async';
import 'package:shared_ui/shared_ui.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../models/session_preferences.dart';
import '../../cubits/session_preferences_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/app/connection_mode_service.dart';
import '../../services/host/host_interactive_shell.dart';
import '../../utils/ui/app_keys.dart';
import '../../utils/debounce/debounce.dart';
import 'runtime_target_picker.dart';
import 'session_config_constants.dart';
import 'session_llm_path_settings_row.dart';

class SessionConfigWorkspace extends StatelessWidget {
  const SessionConfigWorkspace({this.showHeading = true, super.key});

  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeading) ...[
          _SessionHeading(
            title: l10n.session.session,
            subtitle: l10n.session.pageSubtitle,
          ),
          const SizedBox(height: 16),
        ],
        const Expanded(child: _SessionControls()),
      ],
    );
  }
}

class _SessionHeading extends StatelessWidget {
  const _SessionHeading({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final styles = TpTextStyles.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: styles.lgSemiboldSnug),
        const SizedBox(height: 6),
        Text(subtitle, style: styles.mutedMd),
      ],
    );
  }
}

class _SessionControls extends StatefulWidget {
  const _SessionControls();

  @override
  State<_SessionControls> createState() => _SessionControlsState();
}

class _SessionControlsState extends State<_SessionControls> {
  SessionPreferencesCubit? _cubit;
  var _controllersReady = false;
  late final TextEditingController _sshCwdController;
  late final FocusNode _sshCwdFocus;
  late final Debouncer _sshCwdPersistDebouncer;
  String _lastSyncedSshCwd = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cubit ??= context.read<SessionPreferencesCubit>();
    if (_controllersReady) return;
    _controllersReady = true;
    _sshCwdPersistDebouncer = Debouncer(
      tag: 'session_ssh_default_working_directory',
      duration: kSessionPathPersistDebounce,
    );
    _sshCwdFocus = FocusNode()..addListener(_onSshCwdFocusChanged);
    final sshCwd = _cubit!.state.preferences.defaultSshWorkingDirectory;
    _sshCwdController = TextEditingController(text: sshCwd);
    _lastSyncedSshCwd = sshCwd;
  }

  @override
  void dispose() {
    _sshCwdPersistDebouncer.dispose();
    _sshCwdFocus.removeListener(_onSshCwdFocusChanged);
    _sshCwdFocus.dispose();
    _sshCwdController.dispose();
    super.dispose();
  }

  void _syncFromState(String sshCwd) {
    if (sshCwd != _lastSyncedSshCwd) {
      _sshCwdPersistDebouncer.cancel();
      _lastSyncedSshCwd = sshCwd;
      _sshCwdController.value = TextEditingValue(
        text: sshCwd,
        selection: TextSelection.collapsed(offset: sshCwd.length),
      );
    }
  }

  Future<void> _persistSshCwdFromField() async {
    if (!mounted) return;
    final cubit = _cubit!;
    final trimmed = _sshCwdController.text.trim();
    final stored = cubit.state.preferences.defaultSshWorkingDirectory.trim();
    if (trimmed == stored) return;
    await cubit.setDefaultSshWorkingDirectory(_sshCwdController.text);
  }

  void _onSshCwdFocusChanged() {
    if (!mounted) return;
    if (!_sshCwdFocus.hasFocus) {
      _flushSshCwdPersist();
    }
  }

  void _scheduleDebouncedSshCwdPersist() {
    _sshCwdPersistDebouncer(() {
      if (mounted) {
        _persistSshCwdFromField();
      }
    });
  }

  void _flushSshCwdPersist() {
    if (!mounted) return;
    _sshCwdPersistDebouncer.cancel();
    _persistSshCwdFromField();
  }

  Future<void> _resetSshCwd() async {
    _sshCwdPersistDebouncer.cancel();
    _sshCwdController.clear();
    await _cubit!.setDefaultSshWorkingDirectory('');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cubit = _cubit!;
    final isSshMode = context.select<ConnectionModeService, bool>(
      (service) => service.isSshMode,
    );

    return BlocSelector<
      SessionPreferencesCubit,
      SessionPreferencesState,
      _SessionControlsSnapshot
    >(
      selector: (state) => _SessionControlsSnapshot.from(state.preferences),
      builder: (context, snapshot) {
        _syncFromState(snapshot.defaultSshWorkingDirectory);
        final shells = HostInteractiveShell.discoverSpecs();
        return SingleChildScrollView(
          child: TpCard.outlined(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const RuntimeTargetPicker(),
                if (isSshMode) ...[
                  TpPreferenceStack(
                    title: l10n.ssh.defaultWorkingDirectoryTitle,
                    subtitle: l10n.ssh.defaultWorkingDirectorySubtitle,
                    body: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _sshCwdController,
                            focusNode: _sshCwdFocus,
                            decoration: const InputDecoration(
                              hintText: '~/work/workspace',
                              hintMaxLines: 1,
                              floatingLabelBehavior:
                                  FloatingLabelBehavior.never,
                            ),
                            onChanged: (_) => _scheduleDebouncedSshCwdPersist(),
                            onSubmitted: (_) => _flushSshCwdPersist(),
                          ),
                        ),
                        const SizedBox(width: 6),
                        TextButton(
                          onPressed: snapshot.defaultSshWorkingDirectory.isEmpty
                              ? null
                              : _resetSshCwd,
                          child: Text(l10n.cli.executablePathReset),
                        ),
                      ],
                    ),
                    showDividerBelow: true,
                  ),
                  TpPreferenceRow(
                    title: 'SSH 使用 bash 登录环境',
                    subtitle:
                        '通过 bash -lc 启动远端 flashskyai，以便读取远端 shell 配置中的 PATH。',
                    trailing: Switch(
                      value: snapshot.sshUseLoginShell,
                      onChanged: (value) => cubit.setSshUseLoginShell(value),
                    ),
                    showDividerBelow: true,
                  ),
                ],
                if (kShowLlmConfigPathSetting)
                  const SessionLlmConfigPathSettingsRow(),
                TpPreferenceRow(
                  title: l10n.terminal.defaultShellTitle,
                  subtitle: l10n.terminal.defaultShellDescription,
                  trailing: SizedBox(
                    width: 220,
                    child: TpCompactSelect<String>(
                      value: snapshot.defaultTerminalShellPath,
                      entries: [
                        ('', l10n.terminal.defaultShellAuto),
                        for (final shell in shells)
                          (shell.executable, shell.menuLabel),
                        if (snapshot.defaultTerminalShellPath.isNotEmpty &&
                            !shells.any(
                              (shell) =>
                                  shell.executable ==
                                  snapshot.defaultTerminalShellPath,
                            ))
                          (
                            snapshot.defaultTerminalShellPath,
                            HostInteractiveShell.menuLabelFor(
                              snapshot.defaultTerminalShellPath,
                            ),
                          ),
                      ],
                      onChanged: (value) => unawaited(
                        cubit.setDefaultTerminalShellPath(value ?? ''),
                      ),
                    ),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.terminal.scrollbackLinesTitle,
                  subtitle: l10n.terminal.scrollbackLinesDescription,
                  trailing: SizedBox(
                    width: 120,
                    child: TextFormField(
                      initialValue: '${snapshot.terminalScrollbackLines}',
                      keyboardType: TextInputType.number,
                      onFieldSubmitted: (value) {
                        final parsed = int.tryParse(value.trim());
                        if (parsed != null) {
                          unawaited(cubit.setTerminalScrollbackLines(parsed));
                        }
                      },
                    ),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.terminal.linkClickOpensInAppTitle,
                  subtitle: l10n.terminal.linkClickOpensInAppDescription,
                  trailing: Switch(
                    key: AppKeys.terminalLinkClickOpensInAppSwitch,
                    value: snapshot.terminalLinkClickOpensInApp,
                    onChanged: (value) =>
                        cubit.setTerminalLinkClickOpensInApp(value),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.autoLaunchAllMembersTitle,
                  subtitle: l10n.autoLaunchAllMembersDescription,
                  trailing: Switch(
                    key: AppKeys.autoLaunchAllMembersOnConnectSwitch,
                    value: snapshot.autoLaunchAllMembersOnConnect,
                    onChanged: (value) =>
                        cubit.setAutoLaunchAllMembersOnConnect(value),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.reclaimIdleTerminalsTitle,
                  subtitle: l10n.reclaimIdleTerminalsDescription,
                  trailing: Switch(
                    value: snapshot.reclaimIdleTerminals,
                    onChanged: (value) =>
                        unawaited(cubit.setReclaimIdleTerminals(value)),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.reclaimIdleTerminalMinutesTitle,
                  subtitle: l10n.reclaimIdleTerminalMinutesDescription,
                  trailing: SizedBox(
                    width: 120,
                    child: TextFormField(
                      initialValue:
                          '${snapshot.reclaimIdleTerminalAfterSeconds ~/ 60}',
                      keyboardType: TextInputType.number,
                      onFieldSubmitted: (value) {
                        final parsed = int.tryParse(value.trim());
                        if (parsed != null) {
                          unawaited(
                            cubit.setReclaimIdleTerminalAfterMinutes(parsed),
                          );
                        }
                      },
                    ),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.openExistingSessionStartsTerminalTitle,
                  subtitle: l10n.openExistingSessionStartsTerminalDescription,
                  trailing: Switch(
                    key: AppKeys.openExistingSessionStartsTerminalSwitch,
                    value: snapshot.openExistingSessionStartsTerminal,
                    onChanged: (value) =>
                        cubit.setOpenExistingSessionStartsTerminal(value),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.chat.submitSwitchesToTerminalTitle,
                  subtitle: l10n.chat.submitSwitchesToTerminalDescription,
                  trailing: Switch(
                    key: AppKeys.chatSubmitSwitchesToTerminalSwitch,
                    value: snapshot.chatSubmitSwitchesToTerminal,
                    onChanged: (value) =>
                        cubit.setChatSubmitSwitchesToTerminal(value),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.scopeSessionsToSelectedTeamTitle,
                  subtitle: l10n.scopeSessionsToSelectedTeamDescription,
                  trailing: Switch(
                    key: AppKeys.scopeSessionsToSelectedTeamSwitch,
                    value: snapshot.scopeSessionsToSelectedTeam,
                    onChanged: (value) =>
                        cubit.setScopeSessionsToSelectedTeam(value),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.notifyOnSessionIdleTitle,
                  subtitle: l10n.notifyOnSessionIdleDescription,
                  trailing: Switch(
                    value: snapshot.notifyOnSessionIdle,
                    onChanged: (value) => cubit.setNotifyOnSessionIdle(value),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.git.changesHorizontalScrollTitle,
                  subtitle: l10n.git.changesHorizontalScrollDescription,
                  trailing: Switch(
                    value: snapshot.gitChangesHorizontalScrollEnabled,
                    onChanged: (value) =>
                        cubit.setGitChangesHorizontalScrollEnabled(value),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.git.autoFetchTitle,
                  subtitle: l10n.git.autoFetchDescription,
                  trailing: Switch(
                    value: snapshot.gitAutoFetchEnabled,
                    onChanged: (value) => cubit.setGitAutoFetchEnabled(value),
                  ),
                  showDividerBelow: true,
                ),
                TpPreferenceRow(
                  title: l10n.git.autoFetchIntervalTitle,
                  subtitle: l10n.git.autoFetchIntervalDescription,
                  trailing: TpCompactSelect<int>(
                    value: snapshot.gitAutoFetchIntervalMinutes,
                    entries: [
                      for (final minutes in {
                        1,
                        5,
                        15,
                        snapshot.gitAutoFetchIntervalMinutes,
                      }.toList()..sort())
                        (
                          minutes,
                          l10n.git.autoFetchIntervalMinutesOption(
                            minutes: minutes,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        unawaited(cubit.setGitAutoFetchIntervalMinutes(value));
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SessionControlsSnapshot {
  const _SessionControlsSnapshot({
    required this.defaultSshWorkingDirectory,
    required this.sshUseLoginShell,
    required this.defaultTerminalShellPath,
    required this.terminalScrollbackLines,
    required this.terminalLinkClickOpensInApp,
    required this.autoLaunchAllMembersOnConnect,
    required this.reclaimIdleTerminals,
    required this.reclaimIdleTerminalAfterSeconds,
    required this.openExistingSessionStartsTerminal,
    required this.chatSubmitSwitchesToTerminal,
    required this.scopeSessionsToSelectedTeam,
    required this.notifyOnSessionIdle,
    required this.gitAutoFetchEnabled,
    required this.gitAutoFetchIntervalMinutes,
    required this.gitChangesHorizontalScrollEnabled,
  });

  final String defaultSshWorkingDirectory;
  final bool sshUseLoginShell;
  final String defaultTerminalShellPath;
  final int terminalScrollbackLines;
  final bool terminalLinkClickOpensInApp;
  final bool autoLaunchAllMembersOnConnect;
  final bool reclaimIdleTerminals;
  final int reclaimIdleTerminalAfterSeconds;
  final bool openExistingSessionStartsTerminal;
  final bool chatSubmitSwitchesToTerminal;
  final bool scopeSessionsToSelectedTeam;
  final bool notifyOnSessionIdle;
  final bool gitAutoFetchEnabled;
  final int gitAutoFetchIntervalMinutes;
  final bool gitChangesHorizontalScrollEnabled;

  static _SessionControlsSnapshot from(SessionPreferences preferences) {
    return _SessionControlsSnapshot(
      defaultSshWorkingDirectory: preferences.defaultSshWorkingDirectory,
      sshUseLoginShell: preferences.sshUseLoginShell,
      defaultTerminalShellPath: preferences.defaultTerminalShellPath,
      terminalScrollbackLines: preferences.terminalScrollbackLines,
      terminalLinkClickOpensInApp: preferences.terminalLinkClickOpensInApp,
      autoLaunchAllMembersOnConnect: preferences.autoLaunchAllMembersOnConnect,
      reclaimIdleTerminals: preferences.reclaimIdleTerminals,
      reclaimIdleTerminalAfterSeconds:
          preferences.reclaimIdleTerminalAfterSeconds,
      openExistingSessionStartsTerminal:
          preferences.openExistingSessionStartsTerminal,
      chatSubmitSwitchesToTerminal: preferences.chatSubmitSwitchesToTerminal,
      scopeSessionsToSelectedTeam: preferences.scopeSessionsToSelectedTeam,
      notifyOnSessionIdle: preferences.notifyOnSessionIdle,
      gitAutoFetchEnabled: preferences.gitAutoFetchEnabled,
      gitAutoFetchIntervalMinutes: preferences.gitAutoFetchIntervalMinutes,
      gitChangesHorizontalScrollEnabled:
          preferences.gitChangesHorizontalScrollEnabled,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is _SessionControlsSnapshot &&
        other.defaultSshWorkingDirectory == defaultSshWorkingDirectory &&
        other.sshUseLoginShell == sshUseLoginShell &&
        other.defaultTerminalShellPath == defaultTerminalShellPath &&
        other.terminalScrollbackLines == terminalScrollbackLines &&
        other.terminalLinkClickOpensInApp == terminalLinkClickOpensInApp &&
        other.autoLaunchAllMembersOnConnect == autoLaunchAllMembersOnConnect &&
        other.reclaimIdleTerminals == reclaimIdleTerminals &&
        other.reclaimIdleTerminalAfterSeconds ==
            reclaimIdleTerminalAfterSeconds &&
        other.openExistingSessionStartsTerminal ==
            openExistingSessionStartsTerminal &&
        other.chatSubmitSwitchesToTerminal == chatSubmitSwitchesToTerminal &&
        other.scopeSessionsToSelectedTeam == scopeSessionsToSelectedTeam &&
        other.notifyOnSessionIdle == notifyOnSessionIdle &&
        other.gitAutoFetchEnabled == gitAutoFetchEnabled &&
        other.gitAutoFetchIntervalMinutes == gitAutoFetchIntervalMinutes &&
        other.gitChangesHorizontalScrollEnabled ==
            gitChangesHorizontalScrollEnabled;
  }

  @override
  int get hashCode => Object.hash(
    defaultSshWorkingDirectory,
    sshUseLoginShell,
    defaultTerminalShellPath,
    terminalScrollbackLines,
    terminalLinkClickOpensInApp,
    autoLaunchAllMembersOnConnect,
    reclaimIdleTerminals,
    reclaimIdleTerminalAfterSeconds,
    openExistingSessionStartsTerminal,
    chatSubmitSwitchesToTerminal,
    scopeSessionsToSelectedTeam,
    notifyOnSessionIdle,
    gitAutoFetchEnabled,
    gitAutoFetchIntervalMinutes,
    gitChangesHorizontalScrollEnabled,
  );
}
