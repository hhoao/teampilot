import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    hide AgentCapability;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

import '../storage/home_storage.dart';

final class AppAgentExecutionHostServices
    implements
        AgentExecutionEnvironmentServices,
        AgentCapabilitySource,
        ClaudeExecutionHostServices,
        CodexExecutionHostServices,
        GeminiExecutionHostServices,
        GrokExecutionHostServices,
        AntigravityExecutionHostServices,
        QoderCnExecutionHostServices,
        TerminalResourceHostServices {
  AppAgentExecutionHostServices({
    required HomeStorage storage,
    required AgentHostEnvironment hostEnvironment,
    CliBootstrap? bootstrap,
    Map<AgentId, List<AgentCapability>> hostCapabilities = const {},
  }) : _storage = storage,
       _hostEnvironment = hostEnvironment,
       _bootstrap = bootstrap,
       _hostCapabilities = hostCapabilities;

  final HomeStorage _storage;
  final AgentHostEnvironment _hostEnvironment;
  final CliBootstrap? _bootstrap;
  final Map<AgentId, List<AgentCapability>> _hostCapabilities;
  late final AppProviderCatalog _providerCatalog = _hostEnvironment
      .providerCatalogOf(_storage);

  @override
  AgentHostEnvironment get hostEnvironment => _hostEnvironment;

  @override
  TerminalResourceHost? get terminalResources =>
      _hostEnvironment.terminalResources;

  @override
  AgentHomeStorage get storage => _storage;

  @override
  AppProviderCatalog get providerCatalog => _providerCatalog;

  @override
  bool supports(Type port) =>
      port == AgentExecutionEnvironmentServices ||
      port == AgentHostEnvironmentServices ||
      port == AgentCapabilitySource ||
      port == ClaudeExecutionHostServices ||
      port == CodexExecutionHostServices ||
      port == GeminiExecutionHostServices ||
      port == GrokExecutionHostServices ||
      port == AntigravityExecutionHostServices ||
      port == QoderCnExecutionHostServices;

  @override
  ClaudeAcpAuthSource? get claudeAcpAuthSource => _bootstrap
      ?.entry<ClaudeBootstrapEntry>(const AgentId('claude'))
      ?.acpAuthSource;

  @override
  String Function(String cliExecutable)? get claudeLocateAdapter =>
      (_) => locateClaudeAcpAdapter();

  @override
  CodexAcpAuthSource? get codexAcpAuthSource => _bootstrap
      ?.entry<CodexBootstrapEntry>(const AgentId('codex'))
      ?.acpAuthSource;

  @override
  String Function(String cliExecutable)? get codexLocateAdapter =>
      (_) => locateCodexAcpAdapter();

  @override
  String Function()? get codexPathSource => _bootstrap
      ?.entry<CodexBootstrapEntry>(const AgentId('codex'))
      ?.codexPathSource;

  @override
  AcpAdapterReleaseSource? get acpAdapterReleases =>
      _bootstrap?.acpAdapterReleases;

  @override
  AcpCredentialSource? get geminiCredentialSource => _bootstrap
      ?.entry<GeminiBootstrapEntry>(const AgentId('gemini'))
      ?.credentialSource;

  @override
  AcpCredentialSource? get grokCredentialSource => _bootstrap
      ?.entry<GrokBootstrapEntry>(const AgentId('grok'))
      ?.credentialSource;

  @override
  AgentOAuthCredentialAuthority? get grokOAuthAuthority =>
      _bootstrap?.entry<GrokBootstrapEntry>(const AgentId('grok'))?.authority;

  @override
  String? get antigravityModel => null;

  @override
  String? get antigravityAdapterPath => null;

  @override
  AcpAdapterInstaller? get antigravityAcpInstaller => _bootstrap
      ?.entry<AntigravityBootstrapEntry>(const AgentId('antigravity'))
      ?.acpInstaller;

  @override
  QoderCnSeedSessionAuth? get qoderCnSeedSessionAuth =>
      ({required providerId, required sessionConfigDir}) =>
          QoderAuthStore(
            fs: _storage.fs,
            basePath: _storage.paths.basePath,
            pathContext: _storage.fs.pathContext,
            machineHome: _storage.context.home,
            namespace: 'qoder-cn',
            useMachineFallback: false,
          ).seedSessionAuth(
            providerId: providerId,
            sessionConfigDir: sessionConfigDir,
          );

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) =>
      _hostCapabilities[id] ?? const [];
}
