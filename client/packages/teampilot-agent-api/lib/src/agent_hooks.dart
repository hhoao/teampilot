import 'package:flutter/widgets.dart' show BuildContext;
import 'package:teampilot_common/agent_id.dart';
import 'agent_ports.dart';
import 'capabilities/cli_session_capability.dart';
import 'prompt/prompt_capability.dart';
import 'host/agent_ssh_session.dart';
import 'models/ssh_profile.dart';
import 'storage/runtime_layout.dart';

/// Log sink used by capability code that has no `AgentContext` at hand.
///
/// Capabilities are constructed `const` in agent definitions, so they cannot
/// take a logger per instance. The host installs its real binding once at
/// startup; until then every call is a no-op.
abstract final class AgentLog {
  AgentLog._();

  static AgentLogger current = const NoopAgentLogger();

  static void install(AgentLogger logger) => current = logger;
}

/// Host classifiers that capability code needs but cannot own.
abstract final class AgentHostHooks {
  AgentHostHooks._();

  /// Whether a filesystem error means the transport died and must propagate
  /// instead of being read as "nothing there". `false` is correct for a
  /// local-only backend.
  static bool Function(Object error) isTransportFailure =
      _neverTransportFailure;

  static bool _neverTransportFailure(Object error) => false;

  /// Unwraps a write overlay so existence checks see the real disk.
  ///
  /// The app installs its overlay-aware version; identity is correct for a
  /// backend without overlays.
  static AgentFileSystem Function(AgentFileSystem fs) diskFileSystem =
      _sameFileSystem;

  static AgentFileSystem _sameFileSystem(AgentFileSystem fs) => fs;

  /// Whether a stat describes a symlink rather than its target.
  ///
  /// `AgentFileStat` deliberately has no link notion (most backends do not);
  /// the host installs a classifier that understands its own stat type.
  static bool Function(AgentFileStat stat) isSymlinkStat = (stat) {
    try {
      return (stat as dynamic).isSymlink as bool;
    } on Object {
      return false;
    }
  };


  /// Whether [fs] is the host's own disk (vs SFTP / WSL / overlay).
  ///
  /// Local backends can read a live SQLite store in place; remote ones need a
  /// snapshot. Defaults to false (the safe, copy-based path).
  static bool Function(AgentFileSystem fs) isLocalFileSystem = (_) => false;

  /// The host's real-disk filesystem, for capability code that must write
  /// outside any injected (possibly remote or overlay) backend.
  static AgentWritableFileSystem Function() localFileSystem =
      _noLocalFileSystem;

  static AgentWritableFileSystem _noLocalFileSystem() =>
      throw UnsupportedError('The host did not install a local filesystem');

  /// Resolves the host-prepared isolated member home for [toolId].
  ///
  /// The host installs the registry-backed implementation; packages call this
  /// instead of importing the app session capability registry.
  static Future<String?> Function({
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
  static Future<PromptMaterializeResult> Function({
    required AgentId cli,
    required PromptMaterializeContext ctx,
    PromptCapability? capability,
    Iterable<PromptContributionProvider>? providers,
  })?
  promptHub;

  /// Cursor allow-list entries for the advertised TeamPilot catalog.
  static List<String> Function()? catalogCursorEntries;

  /// Claude-family (`permissions.allow`) entries for the advertised TeamPilot
  /// catalog. Used by hosts that write a Claude-dialect settings file.
  static List<String> Function()? catalogClaudeAllowEntries;

  /// Resolves the cursor provider id for a session when no explicit resolver
  /// was injected.
  static Future<String?> Function(CliSessionInitContext ctx)?
  cursorProviderId;

  /// Pre-trusts workspace directories for [toolId] at the workspace config
  /// layer. The host installs the registry-backed provisioner.
  static Future<void> Function({
    required String toolId,
    required String workspaceId,
    required List<String> directories,
  })?
  workspaceTrust;

  /// Resolves the local teammate-bus bridge executable for [storage], or null
  /// when the seat is remote (or the bridge is unavailable).
  static String? Function(AgentHomeStorage? storage)? busBridgePath;

  /// Host plumbing for CLIs whose login terminal must run over SSH.
  ///
  /// Returns null on a local work plane. Packages build their own login dialog
  /// with these primitives so the SSH/profile wiring stays in the host.
  static AgentSshLoginContext? Function(
    BuildContext context, {
    required AgentIdentityRef tool,
    required String executable,
  })?
  sshLoginContext;

  /// Copies [source] to [destination] preserving private (0600) staging mode
  /// when the backend supports it.
  ///
  /// Returns false when the backend has no private-copy path; callers then do
  /// a plain copy plus their own mode restriction. The default probes the
  /// backend dynamically (same fallback as `agentLstat`), so staging overlay
  /// filesystems keep their manifest `private` flag without extra wiring.
  static Future<bool> Function({
    required AgentWritableFileSystem fs,
    required String source,
    required String destination,
  })
  copyFilePrivate = ({required fs, required source, required destination}) async {
    try {
      await (fs as dynamic).copyFilePrivate(source, destination);
      return true;
    } on NoSuchMethodError {
      return false;
    }
  };
}

/// Remote login primitives for [sshLoginContext].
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

/// Logger that drops everything; the default before the host installs one.
final class NoopAgentLogger implements AgentLogger {
  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) {}

  const NoopAgentLogger();

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
