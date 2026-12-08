import 'package:acpd/acpd.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// GitHub Copilot CLI speaks ACP on the same binary TeamPilot launches
/// (`copilot --acp --stdio`). Stdio is the default transport; `--stdio` keeps
/// a piped spawn from being read as an interactive TUI.
final class CopilotAcpTranslator extends AcpAgentTranslator {
  const CopilotAcpTranslator();

  @override
  List<String> get flagCandidates => const ['--acp'];

  @override
  List<String> get blockingClientMethods => const [];

  @override
  List<String> get notificationClientMethods => const [];

  @override
  String translateStopError(Object error, {required bool suppressAbort}) {
    if (error is RpcError) {
      if (error.code == ErrorCode.authRequired.code) {
        return acpStopAuthRequired;
      }
      final data = error.data;
      return 'ACP error ${error.code}: ${error.message}'
          '${data == null ? '' : ' $data'}';
    }
    return error.toString();
  }
}

/// Copilot ACP launch and per-seat environment.
///
/// `COPILOT_HOME` is the session tool dir, so `settings.json`,
/// `mcp-config.json`, `hooks/`, and `copilot-instructions.md` stay off the
/// user's `~/.copilot`. GitHub login stays in the OS credential store (or
/// `COPILOT_GITHUB_TOKEN` / `GH_TOKEN` / `GITHUB_TOKEN`), which the CLI reads
/// outside that directory. MCP is staged into `mcp-config.json`, so
/// `session/new` does not forward the same servers again.
final class CopilotAcpCapability
    implements AcpCapability, PackageAcpExecutionCapability {
  const CopilotAcpCapability();

  static const homeEnvKey = 'COPILOT_HOME';
  static const modelEnvKey = 'COPILOT_MODEL';

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable, '--acp', '--stdio'],
  ];

  @override
  AcpAgentTranslator get translator => const CopilotAcpTranslator();

  @override
  Duration get startupTimeout => const Duration(seconds: 45);

  @override
  String? get authenticateMethodId => null;

  @override
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      null;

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
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
  }) {
    final env = Map<String, String>.of(baseEnv);
    env[homeEnvKey] = sessionToolDir;
    env['COPILOT_HOOK_ALLOW_LOCALHOST'] = '1';
    return env;
  }
}

/// Records ACP `usage_update` turns into the app-owned usage log.
final class CopilotAcpUsageLog implements AcpUsageLogCapability {
  const CopilotAcpUsageLog();
}
