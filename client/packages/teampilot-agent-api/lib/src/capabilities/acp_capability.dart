import '../acp/acp_agent_translator.dart';
import '../agent_capability.dart';

/// Credential source injected at construction (tests pass fakes; production
/// wires the credential store). Returning null means "no key configured" and
/// the ACP env simply omits it.
typedef AcpCredentialSource = String? Function();

/// Declares how a CLI is launched as an ACP agent.
///
/// Each ACP-capable CLI exposes: the argv candidates to probe (preference
/// order — the runtime tries the first, falls back on failure), its
/// per-agent translator, and the isolated environment for the agent process.
/// Marker for an ACP agent that appends `usage_update` samples to the per-seat
/// ACP usage JSONL sink. Call sites read this instead of comparing CLI ids.
abstract interface class AcpUsageLogCapability implements AgentCapability {}

/// Marks ACP execution that is composed through the package seat runtime.
abstract interface class PackageAcpExecutionCapability
    implements AgentCapability {}

enum AcpCopyStyle { standard, claudeAdapter, codexAdapter, antigravityAdapter }

/// Optional ACP copy parameters for shared authentication guidance.
abstract interface class AcpCopyStyleCapability implements AgentCapability {
  AcpCopyStyle get copyStyle;

  /// Product name used by the shared sign-in guidance, when more specific.
  String? get loginMethodName;
}

/// Package-owned copy for CLIs that support the root sandbox environment.
abstract interface class RootSandboxEnvCopyCapability
    implements AgentCapability {
  String get rootSandboxEnvSubtitleKey;
  String get rootSandboxEnvConfirmBodyKey;
}

abstract interface class AcpCapability implements AgentCapability {
  /// Maximum time allowed for the ACP startup handshake.
  Duration get startupTimeout => const Duration(seconds: 30);

  /// Binary that speaks ACP on stdio. Gemini returns [cliExecutable].
  String agentExecutable(String cliExecutable);

  /// Full argv candidates (executable + one ACP flag each), probe order.
  List<List<String>> launchArgCandidates(String executable);

  /// Per-agent absorption of ACP protocol quirks.
  AcpAgentTranslator get translator;

  /// ACP `authenticate` methodId after initialize, or null to skip.
  String? get authenticateMethodId;

  /// Spawn-time authenticate method. Default: [authenticateMethodId].
  ///
  /// Cursor returns null when isolated-home `auth.json` already has tokens.
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      authenticateMethodId;

  /// Whether `session/new` should include TeamPilot MCP servers.
  ///
  /// Isolated-home `mcp.json` is still staged for every CLI. Cursor ACP
  /// returns "Failed to initialize session services" when the same HTTP
  /// servers are also forwarded on `session/new`.
  bool get forwardSessionNewMcpServers => true;

  /// Whether an *already open* session tolerates an in-place `session/load`
  /// (the history-reconciliation replay on the live connection).
  ///
  /// Qoder 1.1.81 retires the active session when it receives `session/load`
  /// for it ("session already open (state=active)" → session retired), so
  /// every later `session/prompt` fails with "Session not found". CLIs with
  /// that behavior must declare `false`; the runtime then skips protocol
  /// history replays entirely.
  bool get supportsInPlaceSessionLoad => true;

  /// Extra spawn env needed once the agent-status plugin is staged for this
  /// seat. Empty for every CLI that needs nothing; callers gate on "agent
  /// status staged", never on the CLI identity.
  Map<String, String> get agentStatusEnvironment;

  /// Extra `session/new` `_meta` (for example Claude mixed-seat
  /// `disallowedTools` / `allowedTools`). Default empty.
  Map<String, Object?> sessionNewMeta(Map<String, String> env) => const {};

  /// Env for the agent process: [baseEnv] preserved plus isolated config
  /// dir, injected credentials, and surface identification.
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv,
  });
}
