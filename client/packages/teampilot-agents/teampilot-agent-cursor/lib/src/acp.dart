import 'package:acpd/acpd.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'cursor_auth_artifacts.dart';
import 'cursor_home_layout.dart';
import 'acp_background_liveness.dart';

final class CursorAcpTranslator extends AcpAgentTranslator {
  const CursorAcpTranslator();

  @override
  List<String> get flagCandidates => const [];

  @override
  List<String> get blockingClientMethods => const [
    'cursor/ask_question',
    'cursor/create_plan',
  ];

  /// Documented as notifications, but cursor-agent often sends them as
  /// JSON-RPC requests. The ACP session registrar acks both shapes.
  @override
  List<String> get notificationClientMethods => const [
    'cursor/update_todos',
    'cursor/task',
    'cursor/generate_image',
  ];

  /// Cursor's ACP agent waits for background children and resumes the parent
  /// turn (`backgroundTaskCompletionAction`) only after this capability.
  @override
  bool get advertisesBackgroundSubagents => true;

  @override
  String translateStopError(Object error, {required bool suppressAbort}) {
    if (error is RpcError) {
      return 'ACP error ${error.code}: ${error.message}';
    }
    return error.toString();
  }

  @override
  Map<String, Object?>? translatePrivateSessionUpdate(
    Map<String, Object?> update,
  ) {
    final kind = update['sessionUpdate'];
    if (kind != 'subagent_spawned' && kind != 'subagent_state_update') {
      return null;
    }
    final sessionId = update['subagentSessionId'];
    if (sessionId is! String || sessionId.trim().isEmpty) return null;
    return update;
  }
}

final class CursorAcpCapability
    implements
        AcpCapability,
        PackageAcpExecutionCapability,
        AcpBackgroundLivenessCapability {
  const CursorAcpCapability({
    this.fs,
    this.platform,
    this.environment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment environment;
  final AgentWritableFileSystem? fs;
  final CursorHomePlatform? platform;

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable, 'acp'],
  ];

  @override
  Duration get startupTimeout => const Duration(seconds: 30);

  @override
  String? get authenticateMethodId => 'cursor_login';

  @override
  bool get forwardSessionNewMcpServers => false;

  @override
  bool get supportsAdditionalDirectories => true;

  @override
  bool get supportsInPlaceSessionLoad => true;

  @override
  Map<String, String> get agentStatusEnvironment => const {};

  @override
  Map<String, Object?> sessionNewMeta(Map<String, String> env) => const {};

  @override
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async {
    final home = (env['HOME'] ?? env['USERPROFILE'] ?? '').trim();
    if (home.isEmpty) return authenticateMethodId;
    final filesystem = fs ?? environment.requireLocalFileSystem();
    final layout = CursorHomeLayout(
      pathContext: filesystem.pathContext,
      platform: platform,
    );
    final content = await filesystem.readString(layout.authJson(home));
    if (content != null &&
        CursorAuthArtifacts.authJsonIndicatesLoggedIn(content)) {
      return null;
    }
    return authenticateMethodId;
  }

  @override
  AcpAgentTranslator get translator => const CursorAcpTranslator();

  @override
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
  }) {
    return Map<String, String>.of(baseEnv);
  }

  /// Cursor reports a background launch as a *completed* tool call
  /// (`rawOutput.isBackground`) and never reports when it ends, so the watch
  /// polls the child-agent transcripts / terminal metadata it leaves behind.
  @override
  AcpBackgroundLivenessProbe? createBackgroundLivenessProbe({
    required AgentFileSystem fs,
    required String sessionToolDir,
    required String sessionId,
  }) => CursorBackgroundLivenessProbe(
    fs: fs,
    sessionToolDir: sessionToolDir,
    sessionId: sessionId,
  );
}
