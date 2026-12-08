import 'package:acpd/acpd.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'acp_background_transcript.dart';

/// Claude absorption of ACP protocol quirks. The adapter
/// (`claude-agent-acp`) takes no ACP flag, and no abort workaround is needed.
final class ClaudeAcpTranslator extends AcpAgentTranslator {
  const ClaudeAcpTranslator();

  @override
  List<String> get flagCandidates => const [];

  @override
  List<String> get blockingClientMethods => const [];

  @override
  List<String> get notificationClientMethods => const [];

  /// `claude-agent-acp` routes native child sessions only when the client
  /// advertises an object here; otherwise it flattens the child's text,
  /// thinking and tool calls onto the parent session.
  @override
  Map<String, Object?> get clientCapabilitiesExtensions => const {
    'subagents': <String, Object?>{},
  };

  @override
  String translateStopError(Object error, {required bool suppressAbort}) {
    if (error is RpcError) {
      return 'ACP error ${error.code}: ${error.message}';
    }
    return error.toString();
  }
}

/// Resolved Claude credentials for one ACP launch.
class ClaudeAcpAuth {
  const ClaudeAcpAuth({
    this.apiKey,
    this.authToken,
    this.baseUrl,
    this.official = false,
    this.officialCredentialsPath,
  });

  final String? apiKey;
  final String? authToken;

  /// `ANTHROPIC_BASE_URL` for third-party providers; never set for Official.
  final String? baseUrl;

  /// Official (OAuth) login: no API key / auth token is ever injected.
  final bool official;

  /// Source Official `.credentials.json`. Linking into [CLAUDE_CONFIG_DIR]
  /// is done by PTY `contributeLaunch` / `ensureLinked`, not by this env
  /// builder.
  final String? officialCredentialsPath;
}

typedef ClaudeAcpAuthSource = ClaudeAcpAuth Function();

/// Claude's ACP launch/env declaration. Claude speaks ACP through the
/// `claude-agent-acp` adapter binary, not through the `claude` CLI itself.
final class ClaudeAcpCapability
    implements
        AcpCapability,
        AcpCopyStyleCapability,
        RootSandboxEnvCopyCapability,
        PackageAcpExecutionCapability,
        AcpModeCatalogCapability,
        AcpPreferenceDefaultsCapability,
        AcpBackgroundTranscriptCapability {
  const ClaudeAcpCapability({
    ClaudeAcpAuthSource? authSource,
    String Function(String cliExecutable)? locateAdapter,
  }) : _authSource = authSource,
       _locateAdapter = locateAdapter;

  static const adapterName = 'claude-agent-acp';

  final ClaudeAcpAuthSource? _authSource;
  final String Function(String cliExecutable)? _locateAdapter;

  @override
  AcpCopyStyle get copyStyle => AcpCopyStyle.claudeAdapter;

  @override
  String? get loginMethodName => null;

  @override
  String get rootSandboxEnvSubtitleKey => 'claude.rootSandboxEnvSubtitle';

  @override
  String get rootSandboxEnvConfirmBodyKey => 'claude.rootSandboxEnvConfirmBody';

  /// What `claude-agent-acp` 0.90 puts in `session/new`'s `modes`.
  ///
  /// The adapter builds this list itself (`session-mode.js`
  /// `buildAvailableModes`), so the ids are the adapter's, not the CLI's. It
  /// appends `bypassPermissions` only when bypass is allowed at all — never as
  /// root outside a sandbox, and not when the user's settings disable it — so
  /// a seat can only reach it under [LaunchSecurityPolicy.fullAccess]; hence
  /// [AcpModeDescriptor.requiresFullAccess].
  @override
  List<AcpModeDescriptor> get declaredModes => const [
    AcpModeDescriptor(
      id: 'default',
      nameKey: 'claude.modeManual',
      descriptionKey: 'claude.modeManualHint',
    ),
    AcpModeDescriptor(
      id: 'acceptEdits',
      nameKey: 'claude.modeAcceptEdits',
      descriptionKey: 'claude.modeAcceptEditsHint',
    ),
    AcpModeDescriptor(
      id: 'plan',
      nameKey: 'claude.modePlan',
      descriptionKey: 'claude.modePlanHint',
    ),
    AcpModeDescriptor(
      id: 'auto',
      nameKey: 'claude.modeAuto',
      descriptionKey: 'claude.modeAutoHint',
    ),
    AcpModeDescriptor(
      id: 'bypassPermissions',
      nameKey: 'claude.modeBypass',
      descriptionKey: 'claude.modeBypassHint',
      requiresFullAccess: true,
    ),
  ];

  /// A full-access seat starts in [declaredModes]' bypass entry, with explicit
  /// deep thinking.
  ///
  /// The adapter otherwise resumes in the mode of the transcript's last user
  /// record (or `permissions.defaultMode`), which for an old session is
  /// `default` — "Always ask". Its `effort` option (category `thought_level`)
  /// likewise starts at the adapter's `medium` recommendation. A seat whose
  /// stored policy is `ask` never sees the mode half:
  /// `visibleAcpPreferenceDefaults` drops it, while `thought_level` still
  /// applies. A model that does not offer `high` simply keeps its own effort
  /// (the cubit validates the choice against what the agent advertises).
  @override
  Map<String, String> get preferredAcpValues => const {
    'mode': 'bypassPermissions',
    'thought_level': 'high',
  };

  @override
  String agentExecutable(String cliExecutable) =>
      _locateAdapter?.call(cliExecutable) ?? adapterName;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable],
  ];

  @override
  AcpAgentTranslator get translator => const ClaudeAcpTranslator();

  @override
  Duration get startupTimeout => const Duration(seconds: 30);

  @override
  String? get authenticateMethodId => null;

  @override
  bool get forwardSessionNewMcpServers => true;

  @override
  bool get supportsAdditionalDirectories => true;

  @override
  bool get supportsInPlaceSessionLoad => true;

  @override
  Map<String, String> get agentStatusEnvironment => const {};

  @override
  Map<String, Object?> sessionNewMeta(Map<String, String> env) {
    final raw =
        env[MemberRoleProvision.mixedAcpDisallowedToolsEnvKey]?.trim() ?? '';
    if (raw.isEmpty) return const {};
    final denied = [
      for (final part in raw.split(','))
        if (part.trim().isNotEmpty) part.trim(),
    ];
    if (denied.isEmpty) return const {};
    return {
      'claudeCode': {
        'options': {
          'disallowedTools': denied,
          'allowedTools': List<String>.from(
            MemberRoleProvision.mixedAcpAllowedTools,
          ),
        },
      },
    };
  }

  @override
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      authenticateMethodId;

  @override
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
  }) {
    final env = Map<String, String>.of(baseEnv);
    // Same slot as PTY contributeLaunch: sessionRuntimeToolDir is already
    // `…/runtime/claude`, so do not nest another `/claude`.
    env['CLAUDE_CONFIG_DIR'] = sessionToolDir;
    // Empty strings are an "unset" signal. [mergeAcpProcessEnvironment]
    // drops them so the adapter never sees ANTHROPIC_API_KEY= (API-key mode
    // with no key → Official OAuth reports "Not logged in").
    for (final key in _anthropicKeys) {
      env[key] = '';
    }
    final auth = _authSource?.call();
    if (auth == null) return env;
    if (auth.official) {
      env['CCGUI_CLI_LOGIN_AUTHORIZED'] = '1';
      return env;
    }
    final apiKey = auth.apiKey;
    final authToken = auth.authToken;
    final baseUrl = auth.baseUrl;
    if (apiKey != null) {
      env['ANTHROPIC_API_KEY'] = apiKey;
    } else if (authToken != null) {
      env['ANTHROPIC_AUTH_TOKEN'] = authToken;
    }
    if (baseUrl != null) env['ANTHROPIC_BASE_URL'] = baseUrl;
    return env;
  }

  static const _anthropicKeys = [
    'ANTHROPIC_API_KEY',
    'ANTHROPIC_AUTH_TOKEN',
    'ANTHROPIC_BASE_URL',
  ];

  /// `claude-agent-acp` keeps the SDK transcript under
  /// `$CLAUDE_CONFIG_DIR/projects/<bucket>/<agent session id>.jsonl`, the same
  /// file `claude --resume` reads, so the out-of-turn watch can tail it
  /// instead of replaying the session over ACP.
  @override
  AcpBackgroundTranscriptSource? createBackgroundTranscriptSource({
    required AgentFileSystem fs,
    required String sessionToolDir,
    required String sessionId,
  }) => ClaudeAcpBackgroundTranscriptSource(
    fs: fs,
    sessionToolDir: sessionToolDir,
    sessionId: sessionId,
  );
}
