import '../models/app_provider_config.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Normalized inputs for one headless (one-shot) CLI launch.
///
/// Merges the former `HeadlessLaunchContext` (argv inputs) and
/// `HeadlessLaunchContext` (isolated config-dir provisioning) so a single
/// request drives both argument assembly and provisioning.
final class HeadlessLaunchContext {
  const HeadlessLaunchContext({
    required this.model,
    required this.effort,
    required this.configDir,
    this.provider,
    this.providerId = '',
    this.prompt = '',
    this.agent = '',
    this.workingDirectory,
    this.additionalDirectories = const [],
    this.fixedSessionId,
    this.resumeSessionId,
    this.securityPolicy = LaunchSecurityPolicy.fullAccess,
    this.teamExtraArgs = '',
    this.memberExtraArgs = '',
    this.useWslPaths = false,
    this.expectJson = false,
    this.stream = false,
    this.promptViaStdin = false,
  });

  final AppProviderConfig? provider;
  final String providerId;
  final String prompt;
  final String model;
  final String effort;
  final String agent;
  final String configDir;
  final String? workingDirectory;
  final List<String> additionalDirectories;
  final String? fixedSessionId;
  final String? resumeSessionId;
  final LaunchSecurityPolicy securityPolicy;
  final String teamExtraArgs;
  final String memberExtraArgs;
  final bool useWslPaths;
  final bool expectJson;
  final bool stream;

  /// Deliver [prompt] via the process stdin instead of an argv entry. Used
  /// for long prompts, which would otherwise exceed the ~8k-char cmd.exe
  /// command-line limit for npm `.cmd` shims on Windows.
  final bool promptViaStdin;
}