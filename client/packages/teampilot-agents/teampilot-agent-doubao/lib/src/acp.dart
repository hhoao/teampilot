import 'package:acpd/acpd.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Doubao speaks ACP through the `doubao-acp` adapter, which wraps
/// `doubao -p --output-format stream-json`.
final class DoubaoAcpTranslator extends AcpAgentTranslator {
  const DoubaoAcpTranslator();

  @override
  List<String> get flagCandidates => const [];

  @override
  List<String> get blockingClientMethods => const [];

  @override
  List<String> get notificationClientMethods => const [];

  @override
  String translateStopError(Object error, {required bool suppressAbort}) {
    if (error is RpcError) {
      if (error.code == ErrorCode.authRequired.code) return acpStopAuthRequired;
      if (suppressAbort && error.code == ErrorCode.internalError.code) {
        return acpStopCancelled;
      }
      return 'ACP error ${error.code}: ${error.message}';
    }
    return error.toString();
  }
}

/// Launch declaration for the separate `doubao-acp` adapter.
final class DoubaoAcpCapability
    implements
        AcpCapability,
        PackageAcpExecutionCapability,
        HostedTerminalResourceCapability,
        AcpModeCatalogCapability,
        AcpPreferenceDefaultsCapability {
  const DoubaoAcpCapability({
    String Function(String cliExecutable)? locateAdapter,
  }) : _locateAdapter = locateAdapter;

  /// The permission modes the bundled `doubao-acp` adapter advertises.
  ///
  /// The adapter reports these ids in `session/new`; the package owns the
  /// localized names so the landing and in-session menus do not fall back to
  /// the raw ids. `always_allow` runs tools without asking, so it is the
  /// full-access entry: a full-access seat starts there and an ask seat never
  /// sees the mode pre-applied.
  @override
  List<AcpModeDescriptor> get declaredModes => const [
    AcpModeDescriptor(
      id: 'ask_risky',
      nameKey: 'doubao.modeAskRisky',
      descriptionKey: 'doubao.modeAskRiskyHint',
    ),
    AcpModeDescriptor(
      id: 'ask_always',
      nameKey: 'doubao.modeAskAlways',
      descriptionKey: 'doubao.modeAskAlwaysHint',
    ),
    AcpModeDescriptor(
      id: 'always_allow',
      nameKey: 'doubao.modeAlwaysAllow',
      descriptionKey: 'doubao.modeAlwaysAllowHint',
      requiresFullAccess: true,
    ),
  ];

  /// A full-access seat starts in `always_allow`; an `ask` seat never sees the
  /// mode half (`visibleAcpPreferenceDefaults` drops it).
  @override
  Map<String, String> get preferredAcpValues => const {'mode': 'always_allow'};

  static const adapterName = 'doubao-acp';
  static const cliEnvKey = 'TEAMILOT_CLI_EXECUTABLE';
  static const approvalEnvKey = 'TEAMILOT_ACP_APPROVAL';
  static const binEnvKey = 'DOUBAO_BIN';
  static const permissionEnvKey = 'DOUBAO_PERMISSION_MODE';
  static const sessionDirEnvKey = 'DOUBAO_SESSION_DIR';

  static const permissionModes = ['ask_risky', 'ask_always', 'always_allow'];

  final String Function(String cliExecutable)? _locateAdapter;

  @override
  String agentExecutable(String cliExecutable) {
    final located = _locateAdapter?.call(cliExecutable).trim() ?? '';
    return located.isEmpty ? adapterName : located;
  }

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable],
  ];

  @override
  AcpAgentTranslator get translator => const DoubaoAcpTranslator();

  @override
  Duration get startupTimeout => const Duration(seconds: 30);

  @override
  String? get authenticateMethodId => 'doubao-login';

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
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      authenticateMethodId;

  @override
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
  }) {
    final env = Map<String, String>.of(baseEnv);
    env[sessionDirEnvKey] = sessionToolDir;
    final cli = env[cliEnvKey]?.trim() ?? '';
    if (cli.isNotEmpty) env[binEnvKey] = cli;
    final explicit = env[permissionEnvKey]?.trim() ?? '';
    if (!permissionModes.contains(explicit)) {
      env[permissionEnvKey] = permissionModeForApproval(env[approvalEnvKey]);
    }
    return env;
  }

  @override
  List<HostedTerminalResourceSpec> get hostedTerminalResources => const [
    doubaoSharedTerminalResource,
  ];
}

/// The shared Doubao service that headless `doubao -p` needs.
///
/// `--service-start` launches `doubao --type=service` and exits. Repeating it
/// exits non-zero with "already running", so the status command decides
/// whether the service is actually up.
const doubaoSharedTerminalResource = HostedTerminalResourceSpec(
  id: 'doubao-shared-service',
  displayName: '豆包共享服务',
  arguments: ['--service-start'],
  stopArguments: ['--service-stop'],
  statusArguments: ['--service-status'],
  parsePid: parseDoubaoServicePid,
);

/// Reads the service-task pid from `doubao --service-status`.
int? parseDoubaoServicePid(String output) {
  final match = RegExp(
    r'(?:进程号|PID|pid)[^0-9]*(\d+)',
    caseSensitive: false,
  ).firstMatch(output);
  return match == null ? null : int.tryParse(match.group(1)!);
}

/// Maps a TeamPilot approval chip onto a Doubao `--permission-mode` value.
String permissionModeForApproval(String? approval) {
  final value = approval?.trim() ?? '';
  if (DoubaoAcpCapability.permissionModes.contains(value)) return value;
  if (value == 'full_access' || value == 'never' || value == 'autoApprove') {
    return 'always_allow';
  }
  return 'ask_risky';
}
