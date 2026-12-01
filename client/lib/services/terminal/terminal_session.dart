import 'package:teampilot_common/agent_id.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_alacritty/flutter_alacritty.dart';

import '../cli/cli_executable_validator.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    hide RuntimeTarget;
import './observation/terminal_observation_contributor.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/cli/cli_display_name.dart';
import '../io/filesystem.dart';
import '../event/agent_presence_event.dart';
import '../chat/launch/connect/launch_command_builder.dart';
import '../ssh/ssh_member_session.dart';
import 'observation/modules/activity_observation_module.dart';
import 'observation/modules/launch_start_module.dart';
import 'observation/modules/team_bus_intercept_module.dart';
import 'observation/modules/user_line_module.dart';
import 'observation/terminal_observation_attach.dart';
import 'observation/terminal_observation_bus.dart';
import 'observation/terminal_observation_installer.dart';
import 'observation/terminal_observation_seat.dart';
import '../chat/runtime/pty/pending_user_message.dart';
import 'pty_launch_environment.dart';
import '../chat/runtime/pty/terminal_input_controller.dart';
import '../chat/runtime/pty/terminal_launch_controller.dart';
import '../chat/runtime/pty/terminal_screen_probe_controller.dart';
import 'terminal_session_link_providers.dart';
import 'terminal_transport_starter.dart';
import '../chat/runtime/pty/terminal_activity_tracker.dart';
import '../chat/team_bus/bus_user_line_capture.dart';
import '../../models/workspace_shell_launch_plan.dart';
import '../workspace_dnd/runtime_target.dart';
import '../../utils/logging/logger.dart';
import '../../utils/logging/log_redaction.dart';
import 'terminal_theme_mapper.dart';

export 'observation/terminal_observation_attach.dart';
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show stripColorSchemeReport;
export '../chat/runtime/pty/terminal_input_controller.dart';
export '../chat/runtime/pty/terminal_screen_probe_controller.dart';
export 'terminal_transport_starter.dart' show TransportStarter;

/// Session state: engine, connection lifecycle, links, and turn tracking.
///
/// PTY **operations** (write, paste, submit) go through [input]; grid **probes**
/// through [probe]. Composes controllers per SRP / ISP.
class TerminalSession {
  TerminalSession({
    required this.executable,
    required Filesystem fs,
    this.validateLaunch = true,
    this.usesRemoteTransport = false,
    this.parseExecutable = true,
    this.startupDeadline = const Duration(seconds: 15),
    this.confirmFallback = const Duration(milliseconds: 150),
    TransportStarter? transportStarter,
    int scrollbackLines = 10000,
    TerminalTheme? terminalTheme,
    RuntimeTarget? runtimeTarget,
    TerminalLaunchController? launchController,
    TerminalInputController? inputController,
    TerminalScreenProbeController? probeController,
    TerminalSessionLinkProviders? linkProviders,
    required AgentExecutionCapabilities executionCapabilities,
    AgentCapabilityCatalog? cliRegistry,
    this.onPresenceInputsChanged,
  }) : _scrollbackLines = scrollbackLines,
       _executionCapabilities = executionCapabilities,
       _cliRegistry = cliRegistry,
       _runtimeTarget = runtimeTarget,
       _linkFilesystem = fs,
       _ownsActivityTracker = launchController?.activityTracker == null,
       engine = TerminalEngine(
         config: terminalTheme == null
             ? TerminalConfig.defaults().copyWith(
                 scrolling: TerminalConfig.defaults().scrolling.copyWith(
                   history: scrollbackLines,
                 ),
               )
             : terminalConfigFromTheme(
                 terminalTheme,
                 scrollbackLines: scrollbackLines,
               ),
       ),
       activityTracker =
           launchController?.activityTracker ?? TerminalActivityTracker(),
       _linkProvidersHolder = linkProviders {
    _terminalTheme = terminalTheme;
    _launch =
        launchController ??
        TerminalLaunchController(
          engine: engine,
          activityTracker: activityTracker,
          startupDeadline: startupDeadline,
          confirmFallback: confirmFallback,
          validateLaunch: validateLaunch,
          cliName: () => _launchCliName,
          transportStarter: transportStarter,
          scrollbackLines: scrollbackLines,
          terminalTheme: () => _terminalTheme,
        );
    probe = probeController ?? TerminalScreenProbeController(engine: engine);
    input =
        inputController ??
        TerminalInputController(
          launch: _launch,
          onTurnStart: markUserTurnStarted,
          defaultFullscreenSettleDelay: _defaultFullscreenSettleDelay,
        );
    _wireLaunchCallbacks();
    _wireEngineOutput();
    // The boot-frame listener is NOT attached here: no observation has bound
    // yet, so `presenceSeat` is still null and the seat-gating rule forbids a
    // push in that window. The bind path is the only place the seat key is
    // known, so it is the only attach site (`_bindObservation`).
  }

  final int _scrollbackLines;
  final AgentExecutionCapabilities _executionCapabilities;

  AgentExecutionCapabilities get executionCapabilities =>
      _executionCapabilities;
  final AgentCapabilityCatalog? _cliRegistry;
  TerminalTheme? _terminalTheme;

  final String executable;
  final bool validateLaunch;
  final bool usesRemoteTransport;
  final bool parseExecutable;
  final Duration startupDeadline;
  final Duration confirmFallback;

  final TerminalEngine engine;
  final TerminalActivityTracker activityTracker;

  /// True when this session created [activityTracker]; false when it was
  /// injected through `launchController`, in which case another owner controls
  /// its presence-push listener.
  final bool _ownsActivityTracker;

  /// Fired when this session's agent-presence inputs change (turn latch, boot
  /// frame). The domain layer only signals "re-read me"; the binding layer
  /// reads [presenceSeat] and composes the actual availability.
  ///
  /// Re-pointable: the presence consumer binds the active target's sessions and
  /// clears them when the target changes, so read the current value (never
  /// cache it) and expect it to be null when no consumer is attached.
  void Function()? onPresenceInputsChanged;

  /// Identity of the bound observation seat, or null when no observation with
  /// a non-empty session + member id is currently bound.
  PresenceSeatKey? _presenceSeat;
  PresenceSeatKey? get presenceSeat => _presenceSeat;

  /// PTY writes and full-screen input injection.
  late final TerminalInputController input;

  /// Mirror-grid reads for automation ACK.
  late final TerminalScreenProbeController probe;

  late final TerminalLaunchController _launch;
  final TerminalSessionLinkProviders? _linkProvidersHolder;
  final Filesystem _linkFilesystem;
  TerminalSessionLinkProviders? _linkProviders;
  final _parkedSubmissions = StreamController<PendingUserMessage>.broadcast();
  final _observationInstaller = TerminalObservationInstaller();
  TerminalObservationBus? _observationBus;
  TerminalObservationBinding? _observationBinding;
  TeamBusInterceptModule? _teamBusIntercept;

  bool _userTurnActive = false;
  bool get userTurnActive => _userTurnActive;
  void markUserTurnStarted() {
    _userTurnActive = true;
    activityTracker.latchTurnQuietBaseline();
    onPresenceInputsChanged?.call();
  }

  void markUserTurnIdle() {
    _userTurnActive = false;
    onPresenceInputsChanged?.call();
  }

  void _onBootFrameChanged(bool bootReady) => onPresenceInputsChanged?.call();

  SshMemberSession? sshMemberSession;

  Map<String, String>? _extraEnvironment;
  Map<String, String>? _ptyEnvironment;
  PreparedTerminalSpawn? _preparedSpawn;
  int _terminalFeedClaims = 0;
  StreamSubscription<Uint8List>? _engineOutputSubscription;

  String _launchCwd = '';
  String _launchCliName = 'CLI';
  RuntimeTarget? _runtimeTarget;

  RuntimeTarget get runtimeTarget => _runtimeTarget ?? _localRuntimeTarget('');

  TerminalPathDropBehavior _pathDropBehavior =
      TerminalPathDropBehavior.defaultFor(usesFullScreenInput: false);
  TerminalPathDropBehavior get pathDropBehavior => _pathDropBehavior;

  static RuntimeTarget _localRuntimeTarget(String workingDirectory) =>
      Platform.isWindows
      ? RuntimeTarget.localWindows(workingDirectory: workingDirectory)
      : RuntimeTarget.localPosix(workingDirectory: workingDirectory);

  /// Path-namespace target for an SSH member PTY (drag-drop projection).
  static const sshPathRuntimeTarget = RuntimeTarget.ssh();

  Duration _defaultFullscreenSettleDelay() =>
      (_runtimeTarget?.namespace.isSsh ?? false)
      ? const Duration(milliseconds: 500)
      : TerminalInputController.fullScreenSubmitDelay;

  List<TerminalLinkProvider> get linkProviders =>
      (_linkProviders ??=
              _linkProvidersHolder ??
              TerminalSessionLinkProviders(engine: engine, fs: _linkFilesystem))
          .build(_launchCwd);

  Stream<PendingUserMessage> get parkedUserSubmissions =>
      _parkedSubmissions.stream;

  /// Screen-paint notifications from the seat observation bus, if attached.
  Stream<void>? get observationPainted => _observationBus?.painted;

  bool isUnreadParkedMessage(String id) =>
      _teamBusIntercept?.isUnreadParkedMessage(id) ?? false;

  bool get isDisposed => _launch.isDisposed;
  int get viewWidth => _launch.pendingViewportCols;
  int get viewHeight => _launch.pendingViewportRows;
  bool get isRunning => _launch.isRunning;
  bool get isConnecting => _launch.isConnecting;
  bool get isConnected => _launch.isConnected;
  bool get startFailed => _launch.startFailed;
  bool get transportReadyForIo => _launch.transportReadyForIo;

  /// Marks the launch failed (spawn/start error or test kill).
  void failLaunch(String message) => _launch.failLaunch(message);

  /// Local PTY process id when the session transport exposes one.
  int? get pid => _launch.pid;

  Stream<Uint8List> get rawPtyOutput => _launch.packageOutput;
  Stream<int> get processExitCodes => _launch.processExitCodes;
  Stream<Object> get processErrors => _launch.processErrors;

  PreparedTerminalSpawn? get preparedSpawn => _preparedSpawn;

  VoidCallback claimTerminalFeed() {
    _terminalFeedClaims++;
    _launch.setEngineFeedEnabled(false);
    var released = false;
    return () {
      if (released) return;
      released = true;
      _terminalFeedClaims--;
      if (_terminalFeedClaims == 0) _launch.setEngineFeedEnabled(true);
    };
  }

  void setTerminalFeedEnabled(bool enabled) =>
      _launch.setEngineFeedEnabled(enabled);

  void writeTuiInput(Uint8List data) => engine.write(data);

  void _wireLaunchCallbacks() {
    _launch.writeToDisplay = _writeDisplayNotice;
    _launch.onConfirmedRunning = () => _userTurnActive = false;
  }

  void _wireEngineOutput() {
    _engineOutputSubscription?.cancel();
    _engineOutputSubscription = engine.output.listen((data) {
      final forward = _observationBus?.transformInput(data) ?? data;
      if (forward.isNotEmpty) {
        _launch.writeToPty(forward);
      }
    });
  }

  void _writeDisplayNotice(String text) =>
      _launch.feedPtyBytes(Uint8List.fromList(utf8.encode(text)));

  /// Appends synthetic text to the terminal display (not the child PTY).
  void write(String text) => _writeDisplayNotice(text);

  void applyTerminalTheme(TerminalTheme theme) {
    _terminalTheme = theme;
    // Always reconfigure so idle shells match the workbench card before connect
    // and stay aligned when layout terminal theme prefs change.
    engine.reconfigure(
      terminalConfigFromTheme(theme, scrollbackLines: _scrollbackLines),
    );
  }

  void onTerminalPtyResize(int columns, int rows) =>
      _launch.onTerminalPtyResize(columns, rows);

  void onViewportResize(int columns, int rows) =>
      _launch.onViewportResize(columns, rows);

  void connect({
    required String workingDirectory,
    TuiLaunchCommand? launchCommand,
    Map<String, String>? extraEnvironment,
    VoidCallback? onProcessStarted,
    void Function(String message)? onProcessFailed,
    VoidCallback? onProcessExited,
    void Function(String line)? onFirstUserLineSubmitted,
    void Function(String line)? onEveryUserLineSubmitted,
    BusUserInputRouting? busUserInputRouting,
    String? executableOverride,
    TerminalObservationAttach? observation,
  }) {
    if (isDisposed) return;
    _prepareConnect(
      workingDirectory: workingDirectory,
      onProcessStarted: onProcessStarted,
      onProcessFailed: onProcessFailed,
      onProcessExited: onProcessExited,
    );

    final command = launchCommand;
    final launchCli = observation?.cli ?? command?.launchCli;
    _launchCliName = cliDisplayNameForLaunch(launchCli, _executionCapabilities);
    final effectiveExecutable =
        command?.executable ??
        ((executableOverride != null && executableOverride.trim().isNotEmpty)
            ? executableOverride.trim()
            : executable);
    final invocation = command == null
        ? (parseExecutable
              ? CliInvocation.fromExecutable(effectiveExecutable)
              : CliInvocation(executable: effectiveExecutable))
        : null;
    final dialect =
        command?.dialect ??
        (invocation!.usesWsl
            ? PathDialect.wsl
            : (Platform.isWindows ? PathDialect.windows : PathDialect.posix));

    if (!(_runtimeTarget?.namespace.isSsh ?? false)) {
      _runtimeTarget = dialect == PathDialect.wsl
          ? RuntimeTarget.wsl(workingDirectory: workingDirectory)
          : _localRuntimeTarget(workingDirectory);
    }
    final ptyWorkingDirectory =
        command?.workingDirectory ??
        LaunchCommandBuilder.workingDirectoryForProcess(
          workingDirectory,
          dialect: dialect,
        );
    final normalizedEnvironment =
        command?.environment ??
        LaunchCommandBuilder.spellEnvironmentForProcess(
          extraEnvironment,
          addressing: Platform.isWindows
              ? PathAddressing.windows
              : PathAddressing.posix,
          dialect: dialect,
        );
    _extraEnvironment = LaunchCommandBuilder.launchEnvironmentForProcess(
      normalizedEnvironment,
      cliRegistry: _cliRegistry,
    );
    final sshRemote = _runtimeTarget?.namespace.isSsh ?? false;
    _ptyEnvironment = PtyLaunchEnvironment.buildPtyEnvironment(
      _extraEnvironment,
      themeBackground: _terminalTheme?.background,
      inheritHostEnvironment: !sshRemote,
    );

    final launchArgs =
        command?.arguments ??
        invocation!.withArgs(const <String>[], environment: _extraEnvironment);
    final spawnExecutable = command?.executable ?? invocation!.executable;

    if (!_validateBeforeSpawn(spawnExecutable, ptyWorkingDirectory)) {
      return;
    }

    appLogger.d(
      '--------------------------------\n'
      'Starting transport:\n'
      '--------------------------------\n'
      'Executable: $spawnExecutable,\n'
      'Arguments: ${launchArgs.join(' ')},\n'
      'WorkingDirectory: $ptyWorkingDirectory,\n'
      'Environment: ${stringifyEnvironmentForLog(normalizedEnvironment)}\n'
      '--------------------------------\n',
    );

    final terminalBehavior = launchCli == null
        ? null
        : _executionCapabilities.capability<TerminalBehaviorCapability>(
            launchCli,
          );
    if (terminalBehavior != null) {
      _pathDropBehavior = terminalBehavior.pathDropBehavior;
    }

    _bindObservation(
      isWorkspaceShell: false,
      startupExecutable: spawnExecutable,
      observation: observation,
      launchCli: launchCli,
      policy: terminalBehavior,
      onFirstUserLineSubmitted: onFirstUserLineSubmitted,
      onEveryUserLineSubmitted: onEveryUserLineSubmitted,
      busUserInputRouting: busUserInputRouting,
    );

    _launch.onProcessStarted = onProcessStarted;
    _launch.onProcessFailed = onProcessFailed;
    _launch.onProcessExited = onProcessExited;
    _launch.beginStartup();
    _preparedSpawn = PreparedTerminalSpawn(
      executable: spawnExecutable,
      arguments: List<String>.unmodifiable(launchArgs),
      workingDirectory: ptyWorkingDirectory,
      environment: Map<String, String>.unmodifiable(
        _ptyEnvironment ?? const {},
      ),
    );
    _launch.spawnTransport(
      executable: spawnExecutable,
      args: launchArgs,
      cwd: ptyWorkingDirectory,
      environment: _ptyEnvironment,
      cols: viewWidth,
      rows: viewHeight,
    );
  }

  void _prepareConnect({
    required String workingDirectory,
    VoidCallback? onProcessStarted,
    void Function(String message)? onProcessFailed,
    VoidCallback? onProcessExited,
  }) {
    if (_launch.isRunning || _launch.isConnecting) {
      disconnect();
    } else {
      _unbindObservation();
    }
    _launchCwd = workingDirectory;
    _preparedSpawn = null;
    _invalidateLinkProviders();
    _launch.onProcessStarted = onProcessStarted;
    _launch.onProcessFailed = onProcessFailed;
    _launch.onProcessExited = onProcessExited;
  }

  bool _validateBeforeSpawn(String executable, String workingDirectory) {
    if (!validateLaunch) return true;
    final validationError = CliExecutableValidator.validateLaunchSyncFast(
      executable: executable,
      workingDirectory: workingDirectory,
      cliName: _launchCliName,
    );
    if (validationError != null) {
      _launch.failLaunch(validationError);
      return false;
    }
    return true;
  }

  void connectWorkspaceShell({
    required WorkspaceShellLaunchPlan plan,
    VoidCallback? onProcessStarted,
    void Function(String message)? onProcessFailed,
    VoidCallback? onProcessExited,
  }) {
    if (isDisposed) return;
    _launchCliName = 'CLI';
    _prepareConnect(
      workingDirectory: plan.workingDirectory,
      onProcessStarted: onProcessStarted,
      onProcessFailed: onProcessFailed,
      onProcessExited: onProcessExited,
    );
    _runtimeTarget = plan.usesRemoteTransport
        ? const RuntimeTarget.ssh()
        : (plan.dialect == PathDialect.wsl
              ? RuntimeTarget.wsl()
              : _localRuntimeTarget(plan.workingDirectory));
    _extraEnvironment = null;
    _ptyEnvironment = PtyLaunchEnvironment.buildPtyEnvironment(
      null,
      themeBackground: _terminalTheme?.background,
      inheritHostEnvironment: plan.inheritHostEnvironment,
    );

    if (!_validateBeforeSpawn(plan.executable, plan.workingDirectory)) {
      return;
    }
    if (!plan.usesRemoteTransport) {
      final validationError = CliExecutableValidator.validateLaunch(
        executable: plan.executable,
        workingDirectory: plan.workingDirectory,
        cliName: 'CLI',
      );
      if (validationError != null) {
        _launch.failLaunch(validationError);
        return;
      }
    }

    _bindObservation(
      isWorkspaceShell: true,
      startupExecutable: plan.executable,
    );
    _launch.beginStartup();
    _launch.spawnTransport(
      executable: plan.executable,
      args: plan.arguments,
      cwd: plan.workingDirectory,
      environment: _ptyEnvironment,
      cols: viewWidth,
      rows: viewHeight,
    );
  }

  void disconnect() {
    _launch.disconnect();
    _unbindObservation();
    _preparedSpawn = null;
    _ptyEnvironment = null;
    _userTurnActive = false;
  }

  void dispose() {
    if (isDisposed) return;
    final sshMemberSession = this.sshMemberSession;
    this.sshMemberSession = null;
    if (sshMemberSession != null) unawaited(sshMemberSession.close());
    _launch.dispose();
    // Terminal path: this tracker is going away with the session. Never used on
    // unbind, where the listener must stay revivable.
    if (_ownsActivityTracker) {
      activityTracker.disposePresencePush();
    }
    _unbindObservation();
    _invalidateLinkProviders();
    _engineOutputSubscription?.cancel();
    _engineOutputSubscription = null;
    engine.dispose();
    unawaited(_parkedSubmissions.close());
  }

  void _invalidateLinkProviders() {
    _linkProviders?.dispose();
    _linkProvidersHolder?.invalidate();
    _linkProviders = null;
  }

  void _bindObservation({
    required bool isWorkspaceShell,
    required String startupExecutable,
    TerminalObservationAttach? observation,
    AgentId? launchCli,
    TerminalBehaviorCapability? policy,
    void Function(String line)? onFirstUserLineSubmitted,
    void Function(String line)? onEveryUserLineSubmitted,
    BusUserInputRouting? busUserInputRouting,
  }) {
    _unbindObservation();
    final seat = TerminalObservationSeat(
      sessionId: observation?.sessionId ?? '',
      memberId: observation?.memberId ?? '',
      cli: launchCli ?? observation?.cli,
      activityTracker: activityTracker,
      attention: observation?.attention,
      skipPermissions: observation?.skipPermissions,
      policy: policy,
      failLaunch: _launch.failLaunch,
      confirmStarted: _launch.confirmProcessStartedForObservation,
      startupExecutable: startupExecutable,
      cliName: _launchCliName,
      validateLaunch: validateLaunch,
    );
    final bus = TerminalObservationBus(seat: seat);
    final modules = <TerminalObservationContributor>[
      ActivityObservationModule(),
      LaunchStartModule(),
    ];
    if (!isWorkspaceShell) {
      modules.add(
        UserLineModule(
          onFirstUserLineSubmitted: onFirstUserLineSubmitted,
          onEveryUserLineSubmitted: onEveryUserLineSubmitted,
          onTurnStart: markUserTurnStarted,
        ),
      );
      final routing = busUserInputRouting;
      if (routing != null) {
        final intercept = TeamBusInterceptModule(
          routing: routing,
          parkedSubmissions: _parkedSubmissions,
        );
        _teamBusIntercept = intercept;
        modules.add(intercept);
      }
    }
    _observationBus = bus;
    _observationBinding = _observationInstaller.bind(
      bus: bus,
      seat: seat,
      request: TerminalObservationConnectRequest(
        isWorkspaceShell: isWorkspaceShell,
        cliCapabilities: _cliCapabilities(launchCli ?? observation?.cli),
        sessionModules: modules,
      ),
    );
    _launch.attachObservation(bus);
    _presenceSeat = (seat.sessionId.isEmpty || seat.memberId.isEmpty)
        ? null
        : PresenceSeatKey(sessionId: seat.sessionId, memberId: seat.memberId);
    // A bound seat with an owned tracker re-arms the boot push. Detach happens
    // in _unbindObservation (setBootFrameListener(null), the revive path).
    if (_ownsActivityTracker && _presenceSeat != null) {
      activityTracker.setBootFrameListener(_onBootFrameChanged);
    }
  }

  Iterable<AgentCapability> _cliCapabilities(AgentId? cli) {
    if (cli == null) return const [];
    return _executionCapabilities.capabilitiesOf<AgentCapability>(cli);
  }

  void _unbindObservation() {
    _launch.attachObservation(null);
    // Detach, do not dispose: _unbindObservation runs on every rebind, and the
    // tracker must stay revivable by the next _bindObservation.
    if (_ownsActivityTracker) {
      activityTracker.setBootFrameListener(null);
    }
    _presenceSeat = null;
    _observationBinding?.unbind();
    _observationBinding = null;
    _observationBus?.dispose();
    _observationBus = null;
    _teamBusIntercept = null;
  }
}

final class PreparedTerminalSpawn {
  const PreparedTerminalSpawn({
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
    required this.environment,
  });

  final String executable;
  final List<String> arguments;
  final String workingDirectory;
  final Map<String, String> environment;
}
