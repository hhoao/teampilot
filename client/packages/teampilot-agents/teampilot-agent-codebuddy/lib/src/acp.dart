import 'dart:convert';

import 'package:acpd/acpd.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'acp_background_transcript.dart';

/// CodeBuddy ACP quirks.
///
/// The CLI speaks ACP natively on the same binary TeamPilot launches
/// (`codebuddy --acp`). `cbc` is an alias for the same executable.
///
/// The agent sends two private **notifications** (no JSON-RPC id) that
/// TeamPilot never has to answer: `_codebuddy.ai/command` (workspace info)
/// and `_codebuddy.ai/modResidentInvalidate`. They are declared as
/// notifications so a future client-side handler can subscribe without
/// changing the connection's blocking-method set.
final class CodebuddyAcpTranslator extends AcpAgentTranslator {
  const CodebuddyAcpTranslator();

  static const _subagentMetaKey = 'codebuddy.ai/subagent';

  /// Brackets a `session/load` replay on `session_info_update._meta`. The CLI
  /// replays the whole transcript before the load response resolves, so these
  /// markers tell the seat exactly which frames are replay.
  static const _historyReplayMetaKey = 'codebuddy.ai/historyReplay';

  /// Child output is forwarded onto the parent session tagged with the
  /// spawning tool call id, not the `subagent` ref above.
  static const _parentToolCallIdMetaKey = 'codebuddy.ai/parentToolCallId';

  @override
  List<String> get flagCandidates => const ['--acp'];

  @override
  List<String> get blockingClientMethods => const [];

  @override
  List<String> get notificationClientMethods => const [
    '_codebuddy.ai/command',
    '_codebuddy.ai/modResidentInvalidate',
  ];

  /// CodeBuddy multiplexes child-agent frames onto the parent ACP session.
  /// Content frames carry `_meta["codebuddy.ai/parentToolCallId"]` (the
  /// spawning tool call); older builds tag them with
  /// `_meta["codebuddy.ai/subagent"]`. Rendered as ordinary parent updates
  /// they duplicate the child's reasoning, tool calls and final report into
  /// the main conversation.
  ///
  /// Child content is dropped; the child's `subagent_status`
  /// `session_info_update` (a full lifecycle snapshot) is rewritten into the
  /// client-private `subagent_spawned` / `subagent_state_update` shape so the
  /// runtime binds the spawning tool card to the side transcript.
  @override
  AcpSessionUpdateRoute routeSessionUpdate(Map<String, Object?> update) {
    final meta = update['_meta'];
    if (meta is! Map) return (drop: false, privateFrame: null);
    final ref = meta[_subagentMetaKey];
    if (ref is! Map) {
      return _text(meta[_parentToolCallIdMetaKey]) != null
          ? (drop: true, privateFrame: null)
          : (drop: false, privateFrame: null);
    }
    final snapshot = Map<String, Object?>.from(ref);
    if (!_isLifecycleSnapshot(snapshot)) {
      return (drop: true, privateFrame: null);
    }

    final sessionId = _text(snapshot['sessionId']);
    if (sessionId == null) return (drop: true, privateFrame: null);
    final status = _text(snapshot['status']);
    final running = status == null || status == 'running';
    final parentToolCallId = _text(snapshot['parentToolCallId']);
    final name = _text(snapshot['agentNickname']) ?? _text(snapshot['role']);
    final description = _text(snapshot['description']);
    return (
      drop: false,
      privateFrame: {
        'sessionUpdate': running ? 'subagent_spawned' : 'subagent_state_update',
        'subagentSessionId': sessionId,
        if (parentToolCallId != null) 'parentToolCallId': parentToolCallId,
        if (name != null) 'name': name,
        if (description != null) 'task': description,
        if (!running) 'state': status,
      },
    );
  }

  /// Content frames carry only `{version, sessionId}`; lifecycle snapshots add
  /// `parentToolCallId` / `status`.
  static bool _isLifecycleSnapshot(Map<String, Object?> snapshot) =>
      snapshot['parentToolCallId'] != null || snapshot['status'] != null;

  static String? _text(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty ? null : text;
  }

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

  /// CodeBuddy reports auth failures as `stopReason: refusal` plus
  /// `_meta["codebuddy.ai/errorMessage"]` (a JSON string with `code`/`message`)
  /// rather than a JSON-RPC error. Quota and other non-auth failures use the
  /// same channel; their message is surfaced so the turn does not end
  /// silently as a plain `refusal` → `aborted` stop.
  @override
  String? translateStopMeta(StopReason reason, Map<String, Object?> meta) {
    if (reason != StopReason.refusal) return null;
    final raw = meta['codebuddy.ai/errorMessage']?.toString() ?? '';
    if (raw.isEmpty) return null;
    final lower = raw.toLowerCase();
    if (raw.contains('-32000') ||
        lower.contains('auth') ||
        lower.contains('unauthorized') ||
        lower.contains('login')) {
      return acpStopAuthRequired;
    }
    return _errorMessage(raw);
  }

  /// CodeBuddy answers a `session/prompt` with its stop reason, but a run it
  /// drains itself (the `<task-notification>` turn for a finished background
  /// task) has no prompt request to answer. It reports that run's end with a
  /// private notification instead:
  ///
  /// ```json
  /// {"sessionUpdate": "session_end", "stopReason": "end_turn", "_meta": {...}}
  /// ```
  ///
  /// Only the follow-up run emits it — a client-initiated turn ends through
  /// the prompt response — so it is an unambiguous "that out-of-turn run is
  /// over" signal, not a duplicate stop.
  @override
  bool get reportsOutOfTurnRunEnd => true;

  /// `session_info_update` frames carry
  /// `_meta["codebuddy.ai/historyReplay"]: "start" | "end"` around the
  /// `session/load` replay. Reading them lets the seat suppress only the
  /// replayed window, so a resumed run that lands before the first prompt is
  /// not dropped.
  @override
  bool? decodeHistoryReplayMarker(Map<String, Object?> updateMeta) {
    return switch (_text(updateMeta[_historyReplayMetaKey])) {
      'start' => true,
      'end' => false,
      _ => null,
    };
  }

  @override
  StopReason? translateOutOfTurnRunEnd(Map<String, Object?> update) {
    if (update['sessionUpdate'] != 'session_end') return null;
    final raw = update['stopReason'];
    if (raw is! String || raw.isEmpty) return StopReason.endTurn;
    return switch (raw) {
      'cancelled' => StopReason.cancelled,
      'max_tokens' => StopReason.maxTokens,
      'max_turn_requests' => StopReason.maxTurnRequests,
      'refusal' => StopReason.refusal,
      // Unknown/new values still mean the run is over.
      _ => StopReason.endTurn,
    };
  }

  /// Extracts the nested error `message`, falling back to the raw string
  /// when it is not the expected JSON envelope.
  String _errorMessage(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final message = decoded['message'];
        if (message is String && message.isNotEmpty) return message;
      }
    } on FormatException {
      // Not JSON — surface the raw string.
    }
    return raw;
  }
}

/// CodeBuddy's ACP launch/env declaration.
///
/// Auth is the machine's existing login (the CLI resolves it even with a
/// fresh `CODEBUDDY_CONFIG_DIR`), so no `authenticate` call is made —
/// `authenticateMethodId` is null, Cursor-style. `session/new` does not
/// forward MCP servers: TeamPilot stages `<configDir>/mcp.json` instead
/// (`forwardSessionNewMcpServers = false`), matching the CLI's own config
/// precedence.
final class CodebuddyAcpCapability
    implements
        AcpCapability,
        PackageAcpExecutionCapability,
        AcpBackgroundTranscriptCapability {
  const CodebuddyAcpCapability();

  static const configDirEnvKey = 'CODEBUDDY_CONFIG_DIR';

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable, '--acp'],
  ];

  @override
  AcpAgentTranslator get translator => const CodebuddyAcpTranslator();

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
    // The CLI's whole home (settings, mcp.json, skills, plugins, sessions)
    // lives here; `sessionRuntimeToolDir` is already `…/runtime/codebuddy`.
    env[configDirEnvKey] = sessionToolDir;
    return env;
  }

  /// The CLI keeps its ACP session transcript under
  /// `$CODEBUDDY_CONFIG_DIR/projects/<bucket>/<agent session id>.jsonl`, so the
  /// out-of-turn watch can tail it instead of replaying the session over ACP.
  @override
  AcpBackgroundTranscriptSource? createBackgroundTranscriptSource({
    required AgentFileSystem fs,
    required String sessionToolDir,
    required String sessionId,
  }) => CodebuddyAcpBackgroundTranscriptSource(
    fs: fs,
    sessionToolDir: sessionToolDir,
    sessionId: sessionId,
  );
}
