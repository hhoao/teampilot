import 'dart:convert';

import 'package:acpd/acpd.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'acp_background_transcript.dart';
import 'acp_content_router.dart';

/// Qoder CLI ACP quirks.
///
/// The CLI speaks ACP natively (`qodercli --acp`). The flag is hidden from
/// `--help`, so an upstream removal surfaces as "no initialize response" and
/// the runtime marks the CLI unsupported.
final class QoderAcpTranslator extends AcpAgentTranslator {
  const QoderAcpTranslator();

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

  /// Qoder reports a prompt-turn failure as `stopReason: refusal` plus
  /// `_meta["qoder.ai/errorMessage"]` (a JSON string with `code`/`message`).
  /// Quota and auth failures both use that channel; surface the message (or
  /// the sign-in sentinel) so the turn does not end silently as a plain
  /// `refusal` → `aborted` stop. Non-refusal stops keep their plain reason.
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

/// Qoder launch/env declaration.
///
/// The flavor's config-dir env key isolates settings **and** `.auth`. The
/// provider capability seeds `.auth` into `sessionToolDir`; without it
/// `session/new` fails with auth-required, which is why no `authenticate`
/// call is made.
final class QoderAcpCapability
    implements
        AcpCapability,
        PackageAcpExecutionCapability,
        AcpModeCatalogCapability,
        AcpPreferenceDefaultsCapability,
        AcpBackgroundTranscriptCapability,
        AcpContentRoutingCapability {
  const QoderAcpCapability({
    this.transcriptFallbackPrefix = 'qoder',
    this.configDirEnvKey = 'QODER_CONFIG_DIR',
    this.tokenUsageEnvKey = 'QODER_EXPOSE_TOKEN_USAGE',
  });

  /// What `qodercli --acp` puts in `session/new`'s `modes`.
  ///
  /// The adapter reports the same camelCase permission-mode vocabulary as
  /// Claude's (`--permission-mode` accepts the snake_case CLI spellings
  /// `default` / `accept_edits` / `auto` / `dont_ask` / `bypass_permissions`).
  /// Only `bypassPermissions` needs full access: an `ask` seat must not be
  /// offered the mode that skips every prompt.
  @override
  List<AcpModeDescriptor> get declaredModes => const [
    AcpModeDescriptor(
      id: 'default',
      nameKey: 'qoder.modeManual',
      descriptionKey: 'qoder.modeManualHint',
    ),
    AcpModeDescriptor(
      id: 'acceptEdits',
      nameKey: 'qoder.modeAcceptEdits',
      descriptionKey: 'qoder.modeAcceptEditsHint',
    ),
    AcpModeDescriptor(
      id: 'auto',
      nameKey: 'qoder.modeAuto',
      descriptionKey: 'qoder.modeAutoHint',
    ),
    AcpModeDescriptor(
      id: 'dontAsk',
      nameKey: 'qoder.modeDontAsk',
      descriptionKey: 'qoder.modeDontAskHint',
    ),
    AcpModeDescriptor(
      id: 'bypassPermissions',
      nameKey: 'qoder.modeBypass',
      descriptionKey: 'qoder.modeBypassHint',
      requiresFullAccess: true,
    ),
  ];

  /// A full-access seat starts in Qoder's bypass permission mode.
  ///
  /// A new or resumed session otherwise starts in `default` — "Prompts for
  /// approval". A seat whose stored policy is `ask` never sees this:
  /// `visibleAcpPreferenceDefaults` drops the `mode` default.
  @override
  Map<String, String> get preferredAcpValues => const {
    'mode': 'bypassPermissions',
  };

  final String transcriptFallbackPrefix;
  final String configDirEnvKey;
  final String tokenUsageEnvKey;

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable, '--acp'],
  ];

  @override
  AcpAgentTranslator get translator => const QoderAcpTranslator();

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

  /// Qoder retires an active session when it receives `session/load` for it
  /// (own log: "session already open" → "session channel closed, retiring"),
  /// so the next `session/prompt` fails with "Session not found". The runtime
  /// must skip in-place history replays for qoder sessions.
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
    // Qoder zeroes token fields in its transcripts unless this is set; the
    // usage collector reads those files, so the counts must survive.
    env[tokenUsageEnvKey] = '1';
    return env;
  }

  /// Qoder writes `<configDir>/projects/<bucket>/<id>.jsonl`, the same
  /// layout the Claude family uses (Qoder's CLI is Claude-compatible). The
  /// ACP session cannot replay history in place, so tailing this file is the
  /// only way to see out-of-turn work finish.
  @override
  AcpBackgroundTranscriptSource? createBackgroundTranscriptSource({
    required AgentFileSystem fs,
    required String sessionToolDir,
    required String sessionId,
  }) => QoderAcpBackgroundTranscriptSource(
    fs: fs,
    sessionToolDir: sessionToolDir,
    sessionId: sessionId,
    fallbackPrefix: transcriptFallbackPrefix,
  );

  @override
  AcpContentRouter? createContentRouter({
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
