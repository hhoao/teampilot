import 'dart:io';

import '../agent_capability.dart';
import '../launch/cli_headless_launch_arg_provider.dart';
import '../launch/headless_launch_context.dart';

export '../launch/headless_launch_context.dart';

/// A file the service writes into [HeadlessLaunchContext.configDir] before running.
class HeadlessConfigFile {
  const HeadlessConfigFile({
    required this.relativePath,
    required this.contents,
  });

  final String relativePath;
  final String contents;
}

/// Stable readiness semantics for an isolated headless config directory.
enum HeadlessProvisionStatus {
  /// Provider settings and any required credentials were materialized.
  ready,

  /// The selected provider configuration could not be resolved.
  providerMissing,

  /// The provider is configured, but its required credentials are not linked.
  credentialsMissing,

  /// Provisioning cannot complete in the current environment.
  unavailable,
}

/// Result of materializing an isolated CLI config dir for a headless run.
class HeadlessProvisionResult {
  const HeadlessProvisionResult({
    this.extraEnvironment = const {},
    this.warnings = const [],
    this.status = HeadlessProvisionStatus.ready,
  });

  /// Extra process env entries (e.g. `OPENCODE_AUTH_CONTENT`).
  final Map<String, String> extraEnvironment;

  /// Additional machine-readable diagnostics. Readiness is represented by
  /// [status]; callers must not infer it from warning strings.
  final List<String> warnings;

  /// Whether the isolated config dir is ready for a headless run.
  final HeadlessProvisionStatus status;
}

/// Per-CLI one-shot (non-interactive) invocation support, plus credential /
/// settings provisioning for the isolated config dir.
///
/// One implementation per CLI tool, registered alongside [CliSessionCapability]
/// on the tool definition. Pure: it returns data (files, invocation, provision
/// result) and parses stdout; the service owns the filesystem and process
/// execution. A CLI with no provider or credential provisioning needs returns
/// the default [HeadlessProvisionResult] from [provision].
abstract interface class HeadlessCapability
    implements AgentCapability, CliHeadlessLaunchArgProvider {
  /// Executable name resolved to a path by [HeadlessAiService].
  String get executable;

  /// Environment entries required for the isolated config home.
  Map<String, String> buildEnvironment(HeadlessLaunchContext context);

  /// Whether this CLI can run a one-shot headless call.
  bool get isSupported;

  /// Whether this CLI can stream NDJSON events for a one-shot call.
  bool get supportsStreaming;

  /// Whether this CLI can receive the prompt via stdin (omitting/replacing
  /// the argv prompt). Required for long prompts on Windows, where npm
  /// `.cmd` shims go through cmd.exe and its ~8k-char command-line limit.
  bool get supportsPromptStdin;

  /// Config files to materialize into [HeadlessLaunchContext.configDir] first.
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx);

  /// Extract the model's final text from process stdout (unwrap any envelope).
  String extractText(ProcessResult result);

  /// Given one NDJSON stdout line, return the final result text if this line is
  /// the terminal result event, else null. Only meaningful when
  /// [supportsStreaming] and the context requested [HeadlessLaunchContext.stream].
  String? streamResultText(String line);

  /// Materializes provider settings and credentials, returning a stable
  /// [HeadlessProvisionStatus] alongside any diagnostic warnings.
  Future<HeadlessProvisionResult> provision(HeadlessLaunchContext ctx);
}

/// Marker: this CLI can run headless one-shots, but its [HeadlessCapability.provision]
/// does not yet materialize provider credentials into the isolated config dir.
/// AI features hide it until the follow-up provisioning work lands.
abstract interface class HeadlessCredentialProvisioningPendingCapability
    implements AgentCapability {}
