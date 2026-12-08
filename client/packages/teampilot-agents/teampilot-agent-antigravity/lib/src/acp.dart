import 'dart:io';

import 'package:acpd/acpd.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class AntigravityAcpTranslator extends AcpAgentTranslator {
  const AntigravityAcpTranslator();

  @override
  List<String> get flagCandidates => const [];

  @override
  List<String> get blockingClientMethods => const [];

  @override
  List<String> get notificationClientMethods => const [];

  @override
  String translateStopError(Object error, {required bool suppressAbort}) {
    if (error is RpcError) {
      if (suppressAbort && error.message.contains('aborted')) {
        return acpStopCancelled;
      }
      if (error.code == ErrorCode.authRequired.code ||
          (error.code == -32000 &&
              error.message.contains('Authentication required'))) {
        return acpStopAuthRequired;
      }
      return 'ACP error ${error.code}: ${error.message}';
    }
    return error.toString();
  }
}

final class AntigravityAcpCapability
    implements
        AcpCapability,
        AcpCopyStyleCapability,
        PackageAcpExecutionCapability,
        AcpUsageLogCapability,
        AcpModeCatalogCapability,
        AcpPreferenceDefaultsCapability {
  const AntigravityAcpCapability({this.model, this.adapterPath});

  final String? model;
  final String? adapterPath;

  /// The permission modes the 1.4.3 adapter advertises on `session/new`.
  ///
  /// Observed on the wire: `default` / `auto_edit` / `yolo` (current
  /// `default`). `yolo` runs tools without prompts, so it is the full-access
  /// entry.
  @override
  List<AcpModeDescriptor> get declaredModes => const [
    AcpModeDescriptor(
      id: 'default',
      nameKey: 'antigravity.modeManual',
      descriptionKey: 'antigravity.modeManualHint',
    ),
    AcpModeDescriptor(
      id: 'auto_edit',
      nameKey: 'antigravity.modeAutoEdit',
      descriptionKey: 'antigravity.modeAutoEditHint',
    ),
    AcpModeDescriptor(
      id: 'yolo',
      nameKey: 'antigravity.modeYolo',
      descriptionKey: 'antigravity.modeYoloHint',
      requiresFullAccess: true,
    ),
  ];

  /// A full-access seat starts in `yolo` instead of the agent's own `default`
  /// (ask every time); an `ask` seat never sees the mode half
  /// (`visibleAcpPreferenceDefaults` drops it).
  @override
  Map<String, String> get preferredAcpValues => const {'mode': 'yolo'};

  @override
  AcpCopyStyle get copyStyle => AcpCopyStyle.antigravityAdapter;

  @override
  String? get loginMethodName => null;

  @override
  String agentExecutable(String cliExecutable) =>
      adapterPath ??
      (Platform.isWindows ? 'agy_acp_server.exe' : 'agy_acp_server.par');

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    // Probe 1.4.3: --uid is a privilege-drop flag, not an account id.
    // Empty disables the switch; a non-empty value must be an existing group.
    // Always try the empty form first so Android/Windows clients launching a
    // Linux remote adapter also get it; unsupported hosts fall back below.
    [executable, '--uid='],
    [executable],
  ];

  @override
  AcpAgentTranslator get translator => const AntigravityAcpTranslator();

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
  Duration get startupTimeout => const Duration(seconds: 120);

  @override
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
  }) {
    final home = '$sessionToolDir/home';
    final env = Map<String, String>.of(baseEnv)
      ..['HOME'] = home
      ..['USERPROFILE'] = home
      ..['GEMINI_HOME'] = '$home/.gemini';
    final m = model?.trim() ?? '';
    if (m.isNotEmpty) env['AGY_ACP_DEFAULT_MODEL'] = m;
    return env;
  }
}
