import 'dart:convert';

import 'package:acpd/acpd.dart';
import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart'
    show QoderAcpContentRouter;
import 'package:teampilot_common/teampilot_common.dart';

final class QoderCnAcpTranslator extends AcpAgentTranslator {
  const QoderCnAcpTranslator();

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

  @override
  String? translateStopMeta(StopReason reason, Map<String, Object?> meta) {
    if (reason != StopReason.refusal) return null;
    final raw = meta['qoder.ai/errorMessage']?.toString() ?? '';
    if (raw.isEmpty) return null;
    final lower = raw.toLowerCase();
    if (raw.contains('-32000') ||
        lower.contains('authentication') ||
        lower.contains('unauthorized') ||
        lower.contains('not logged in')) {
      return acpStopAuthRequired;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['message'] is String) {
        return (decoded['message'] as String).trim();
      }
    } on FormatException {
      // Not a JSON envelope.
    }
    return raw;
  }
}

final class QoderCnAcpBackgroundTranscriptSource
    extends ProjectsJsonlBackgroundTranscriptSource {
  QoderCnAcpBackgroundTranscriptSource({
    required super.fs,
    required super.sessionToolDir,
    required super.sessionId,
  }) : super(fallbackPrefix: 'qoder-cn', lineAppend: _appendJsonlEvent);
}

bool _appendJsonlEvent(
  List<AiMessage> messages,
  Map<String, dynamic> event, {
  required String Function() fallbackId,
}) {
  if (event['isMeta'] == true) return false;
  return appendClaudeJsonlEvent(messages, event, fallbackId: fallbackId);
}

final class QoderCnAcpCapability
    implements
        AcpCapability,
        PackageAcpExecutionCapability,
        AcpBackgroundTranscriptCapability,
        AcpContentRoutingCapability {
  const QoderCnAcpCapability();

  static const configDirEnvKey = 'QODERCN_CONFIG_DIR';
  static const tokenUsageEnvKey = 'QODERCN_EXPOSE_TOKEN_USAGE';

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable, '--acp'],
  ];

  @override
  AcpAgentTranslator get translator => const QoderCnAcpTranslator();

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
  bool get supportsInPlaceSessionLoad => false;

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
    env[configDirEnvKey] = sessionToolDir;
    env[tokenUsageEnvKey] = '1';
    return env;
  }

  @override
  AcpBackgroundTranscriptSource? createBackgroundTranscriptSource({
    required AgentFileSystem fs,
    required String sessionToolDir,
    required String sessionId,
  }) => QoderCnAcpBackgroundTranscriptSource(
    fs: fs,
    sessionToolDir: sessionToolDir,
    sessionId: sessionId,
  );

  @override
  AcpContentRouter createContentRouter({
    required AgentFileSystem fs,
    required String sessionToolDir,
    required String sessionId,
    required String workingDirectory,
  }) => QoderAcpContentRouter(
    fs: fs,
    sessionToolDir: sessionToolDir,
    sessionId: sessionId,
    workingDirectory: workingDirectory,
  );
}
