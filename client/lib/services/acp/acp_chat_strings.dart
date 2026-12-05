/// User-facing strings for the ACP chat runtime, resolved by the UI layer.
///
/// The cubit stays l10n-free (services/cubits resolve no arb directly); the
/// host injects the localized copy through [AcpChatRuntimeCubit.ensureStrings]
/// before `start`.
library;

import 'acp_session_runtime.dart';

/// Fallback [AcpChatStrings] for hosts that inject no localized copy
/// (tests, embedding shells). Production always injects via the host hook;
/// these English constants only keep the record total.
// TODO(l10n): every production host must inject `acpChatStrings`; these
// defaults are not localized by design.
String _defaultWorkingDirectoryMissing(String path) =>
    'The working directory does not exist: $path';

const AcpChatStrings defaultAcpChatStrings = AcpChatStrings(
  launchFailedVersion: acpLaunchFailedVersion,
  launchFailedAdapter: acpLaunchFailedAdapter,
  launchFailed: 'Failed to start the agent',
  turnFailed: 'Turn failed',
  processExited: 'Agent process exited',
  notLoggedIn:
      "The agent isn't logged in. Sign in under Settings → Providers, then try again.",
  sessionOpenFailed: 'Failed to open the agent session',
  workingDirectoryMissing: _defaultWorkingDirectoryMissing,
);

class AcpChatStrings {
  const AcpChatStrings({
    required this.launchFailedVersion,
    required this.launchFailedAdapter,
    required this.launchFailed,
    required this.turnFailed,
    required this.processExited,
    required this.notLoggedIn,
    this.unsupportedProtocolVersion =
        'This agent uses a newer ACP protocol version than TeamPilot supports. '
        'Update TeamPilot and try again.',
    this.sessionOpenFailed = 'Failed to open the agent session',
    this.workingDirectoryMissing = _defaultWorkingDirectoryMissing,
  });

  /// [acpLaunchFailedVersion] copy: no ACP flag candidate produced a usable
  /// agent (old CLI version).
  final String launchFailedVersion;

  /// The agent answered `initialize` with an ACP version this client cannot
  /// speak (e.g. a v2 agent), so the session never opened.
  final String unsupportedProtocolVersion;

  /// [acpLaunchFailedAdapter] copy: the separate ACP adapter binary is not
  /// installed.
  final String launchFailedAdapter;

  /// Copy for a launch failure that is not a version/flag rejection: the agent
  /// could not be spawned or never completed the handshake.
  final String launchFailed;

  /// Prefix for a turn that ended with a surfaced error.
  final String turnFailed;

  /// Prefix for the agent process dying mid-session (`{exitCode}` appended).
  final String processExited;

  /// Adapter reported the agent is unauthenticated (Official login missing).
  final String notLoggedIn;

  /// `session/new` or `session/load` failed after initialize (agent is
  /// installed, session did not open). Distinct from [launchFailed] so
  /// missing-CLI copy is not used.
  final String sessionOpenFailed;

  /// Local launch preflight: the launch working directory does not exist
  /// (folder moved or deleted). [path] is the missing directory.
  final String Function(String path) workingDirectoryMissing;
}
