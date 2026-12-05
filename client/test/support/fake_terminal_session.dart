import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';
import 'package:teampilot/services/chat/team_bus/bus_user_line_capture.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

/// Recording [TerminalSession] for cubit / smoke tests that assert connect args.
class FakeTerminalSession extends TerminalSession {
  FakeTerminalSession({
    required super.fs,
    super.executable = 'flashskyai',
    super.scrollbackLines = 10000,
  }) : super(
         executionCapabilities: AgentCatalog.instance.executionCapabilities,
       );

  var _running = false;
  final connectedMembers = <String>[];
  final resumedSessions = <String>[];
  final lastFixedSessionIds = <String?>[];
  final lastResumeSessionIds = <String?>[];
  final lastAdditionalDirectoriesLists = <List<String>>[];
  final lastExtraEnvironments = <Map<String, String>?>[];
  final lastObservations = <TerminalObservationAttach?>[];

  @override
  bool get isRunning => _running;

  @override
  void connect({
    required String workingDirectory,
    TuiLaunchCommand? launchCommand,
    Map<String, String>? extraEnvironment,
    void Function()? onProcessStarted,
    void Function(String message)? onProcessFailed,
    void Function()? onProcessExited,
    void Function(String line)? onFirstUserLineSubmitted,
    void Function(String line)? onEveryUserLineSubmitted,
    BusUserInputRouting? busUserInputRouting,
    String? executableOverride,
    TerminalObservationAttach? observation,
  }) {
    final fixedSessionId = launchCommand?.fixedSessionId;
    final resumeSessionId = launchCommand?.resumeSessionId;
    lastFixedSessionIds.add(fixedSessionId);
    lastResumeSessionIds.add(resumeSessionId);
    lastAdditionalDirectoriesLists.add(
      List<String>.from(launchCommand?.additionalDirectories ?? const []),
    );
    final environment = launchCommand?.environment ?? extraEnvironment;
    lastExtraEnvironments.add(
      environment == null ? null : Map<String, String>.from(environment),
    );
    lastObservations.add(observation);
    _running = true;
    if (resumeSessionId != null && resumeSessionId.isNotEmpty) {
      resumedSessions.add(resumeSessionId);
    }
    final memberId = launchCommand?.memberId;
    if (memberId != null && memberId.isNotEmpty) {
      connectedMembers.add(memberId);
    }
    onProcessStarted?.call();
  }

  @override
  void disconnect() {
    _running = false;
  }

  @override
  void dispose() {
    _running = false;
  }
}
