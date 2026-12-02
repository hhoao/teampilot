import 'package:flutter/widgets.dart' show BuildContext;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentHostServices;
import 'package:teampilot_common/teampilot_common.dart';

import 'agent_ports.dart';
import 'capabilities/cli_session_capability.dart';
import 'resource/agent_config_plan.dart';
import 'host/agent_ssh_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'prompt/prompt_capability.dart';
import 'provider/agent_profile_infrastructure.dart';
import 'storage/runtime_layout.dart';

/// Immutable host environment injected into descriptor construction.
///
/// Replaces the process-global `AgentHostHooks` / `AgentLog` bindings: a host
/// builds one environment per home plane and passes it through
/// [AgentHostEnvironmentServices]. Packages read from the injected value, so
/// two runtimes with different hosts never observe each other's wiring.
final class AgentHostEnvironment {
  const AgentHostEnvironment({
    this.logger = const NoopAgentLogger(),
    this.isTransportFailure = neverTransportFailure,
    this.diskFileSystem = sameFileSystem,
    this.isSymlinkStat = defaultIsSymlinkStat,
    this.isLocalFileSystem = neverLocalFileSystem,
    this.localFileSystem,
    this.sessionMemberHome,
    this.promptHub,
    this.configPlanExecutor,
    this.catalogCursorEntries,
    this.catalogClaudeAllowEntries,
    this.cursorProviderId,
    this.workspaceTrust,
    this.busBridgePath,
    this.sshLoginContext,
    this.copyFilePrivate = defaultCopyFilePrivate,
    this.providerCatalog,
    this.launchProviderCatalog,
    this.profileInfrastructure,
    this.terminalResources,
  });

  /// Environment with safe defaults for package fixture tests and CLI paths
  /// that never touch host wiring.
  const AgentHostEnvironment.standard() : this();

  final AgentLogger logger;

  /// Whether a filesystem error means the transport died and must propagate
  /// instead of being read as "nothing there".
  final bool Function(Object error) isTransportFailure;

  /// Unwraps a write overlay so existence checks see the real disk.
  final AgentFileSystem Function(AgentFileSystem fs) diskFileSystem;

  /// Whether a stat describes a symlink rather than its target.
  final bool Function(AgentFileStat stat) isSymlinkStat;

  /// Whether [fs] is the host's own disk (vs SFTP / WSL / overlay).
  final bool Function(AgentFileSystem fs) isLocalFileSystem;

  /// The host's real-disk filesystem, or null when the host has none.
  final AgentWritableFileSystem Function()? localFileSystem;

  /// Resolves the host-prepared isolated member home for [toolId].
  final Future<String?> Function({
    required AgentWritableFileSystem fs,
    required String toolId,
    required RuntimeLayout layout,
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  })?
  sessionMemberHome;

  /// Materializes the TeamPilot prompt for [cli] through the host service.
  final Future<PromptMaterializeResult> Function({
    required AgentId cli,
    required PromptMaterializeContext ctx,
    PromptCapability? capability,
    Iterable<PromptContributionProvider>? providers,
  })?
  promptHub;

  /// Applies a capability-produced config plan through the host interpreter.
  final AgentConfigPlanExecutor? configPlanExecutor;

  /// Cursor allow-list entries for the advertised TeamPilot catalog.
  final List<String> Function()? catalogCursorEntries;

  /// Claude-family (`permissions.allow`) entries for the advertised catalog.
  final List<String> Function()? catalogClaudeAllowEntries;

  /// Resolves the cursor provider id for a session when none was injected.
  final Future<String?> Function(CliSessionInitContext ctx)? cursorProviderId;

  /// Pre-trusts workspace directories for [toolId] at the workspace layer.
  final Future<void> Function({
    required String toolId,
    required String workspaceId,
    required List<String> directories,
  })?
  workspaceTrust;

  /// Resolves the local teammate-bus bridge executable, or null when remote.
  final String? Function(AgentHomeStorage? storage)? busBridgePath;

  /// Host plumbing for CLIs whose login terminal must run over SSH.
  final AgentSshLoginContext? Function(
    BuildContext context, {
    required AgentId tool,
    required String executable,
  })?
  sshLoginContext;

  /// Copies [source] to [destination] preserving private (0600) staging mode.
  final Future<bool> Function({
    required AgentWritableFileSystem fs,
    required String source,
    required String destination,
  })
  copyFilePrivate;

  /// Host provider catalog over a home plane.
  final AppProviderCatalog Function(AgentHomeStorage storage)? providerCatalog;

  /// Host provider catalog over the launch control-plane base path.
  final AppProviderCatalog Function({
    required AgentHomeStorage storage,
    required String basePath,
    required AgentWritableFileSystem fs,
  })?
  launchProviderCatalog;

  /// Host profile metadata/settings infrastructure.
  final AgentProfileInfrastructure Function(AgentHomeStorage storage)?
  profileInfrastructure;

  /// Host-owned registry for long-running terminal resources an agent runtime
  /// starts (shared daemons, service tasks). Null in fixture/test hosts.
  final TerminalResourceHost? terminalResources;

  Future<ApplyResult> applyConfigPlan(
    AgentWritableFileSystem fs,
    ApplyPlan plan,
  ) {
    final executor = configPlanExecutor;
    if (executor == null) {
      throw StateError('The host did not install a config plan executor');
    }
    return executor(fs, plan);
  }

  AgentWritableFileSystem requireLocalFileSystem() {
    final factory = localFileSystem;
    if (factory == null) {
      throw UnsupportedError('The host did not install a local filesystem');
    }
    return factory();
  }

  AppProviderCatalog providerCatalogOf(AgentHomeStorage storage) {
    final factory = providerCatalog;
    if (factory == null) {
      throw StateError('No AppProviderCatalog factory installed');
    }
    return factory(storage);
  }

  AppProviderCatalog providerCatalogForLaunch({
    required AgentHomeStorage storage,
    required String basePath,
    required AgentWritableFileSystem fs,
  }) {
    final factory = launchProviderCatalog;
    if (factory == null) {
      throw StateError('No launch AppProviderCatalog factory installed');
    }
    return factory(storage: storage, basePath: basePath, fs: fs);
  }

  AgentProfileInfrastructure profileInfrastructureOf(AgentHomeStorage storage) {
    final factory = profileInfrastructure;
    if (factory == null) {
      throw StateError('No AgentProfileInfrastructure factory installed');
    }
    return factory(storage);
  }
}

/// Host port that carries an [AgentHostEnvironment] into descriptor construction.
abstract interface class AgentHostEnvironmentServices
    implements AgentHostServices {
  AgentHostEnvironment get hostEnvironment;
}

/// Remote login primitives for [AgentHostEnvironment.sshLoginContext].
final class AgentSshLoginContext {
  const AgentSshLoginContext({
    required this.profile,
    required this.openSession,
    this.locateExecutable,
  });

  final SshProfile profile;
  final AgentSshSessionOpener openSession;

  /// Resolves the CLI executable on the remote machine.
  final Future<String?> Function(AgentSshSession session)? locateExecutable;
}

bool neverTransportFailure(Object error) => false;

AgentFileSystem sameFileSystem(AgentFileSystem fs) => fs;

bool defaultIsSymlinkStat(AgentFileStat stat) {
  try {
    return (stat as dynamic).isSymlink as bool;
  } on Object {
    return false;
  }
}

bool neverLocalFileSystem(AgentFileSystem fs) => false;

Future<bool> defaultCopyFilePrivate({
  required AgentWritableFileSystem fs,
  required String source,
  required String destination,
}) async {
  try {
    await (fs as dynamic).copyFilePrivate(source, destination);
    return true;
  } on NoSuchMethodError {
    return false;
  }
}
