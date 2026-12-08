import 'package:acpd/acpd.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Env flag that registers opencode's `question` tool outside the first-party
/// clients. `opencode acp` sets `OPENCODE_CLIENT=acp`, which is not in the
/// registry allowlist (`app`/`cli`/`desktop`), so ACP sessions only get the
/// tool when this is set.
const opencodeEnableQuestionToolEnvKey = 'OPENCODE_ENABLE_QUESTION_TOOL';

final class OpencodeAcpTranslator extends AcpAgentTranslator {
  const OpencodeAcpTranslator();

  @override
  List<String> get flagCandidates => const [];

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
      return 'ACP error ${error.code}: ${error.message}';
    }
    return error.toString();
  }
}

final class OpencodeAcpCapability
    implements AcpCapability, PackageAcpExecutionCapability {
  const OpencodeAcpCapability();

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable, 'acp'],
  ];

  @override
  Duration get startupTimeout => const Duration(seconds: 30);

  @override
  String? get authenticateMethodId => null;

  @override
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      authenticateMethodId;

  @override
  bool get forwardSessionNewMcpServers => false;

  @override
  bool get supportsAdditionalDirectories => true;

  @override
  bool get supportsInPlaceSessionLoad => true;

  @override
  Map<String, String> get agentStatusEnvironment => const {
    opencodeEnableQuestionToolEnvKey: 'true',
  };

  @override
  Map<String, Object?> sessionNewMeta(Map<String, String> env) => const {};

  @override
  AcpAgentTranslator get translator => const OpencodeAcpTranslator();

  @override
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
  }) {
    // Question tool env is declared by [agentStatusEnvironment]; the ACP
    // attach path merges it only when the agent-status plugin is staged, so an
    // unanswered `Question.ask` can never hang the turn.
    return Map<String, String>.of(baseEnv);
  }
}
