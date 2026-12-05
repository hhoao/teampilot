import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

String describeLaunchSecurityPolicy(LaunchSecurityPolicy policy) {
  return 'LaunchSecurityPolicy('
      'approval: ${policy.approval.name}, '
      'sandbox: ${policy.sandbox.name}, '
      'hookTrust: ${policy.hookTrust.name})';
}

/// A requested launch capability could not be assembled safely.
final class CliLaunchCapabilityException implements Exception {
  const CliLaunchCapabilityException({
    required this.cli,
    required this.contributionKey,
    required this.reason,
    this.exclusiveGroup,
    this.conflictingContributionKey,
  });

  final AgentId cli;
  final String contributionKey;
  final String reason;
  final String? exclusiveGroup;
  final String? conflictingContributionKey;

  /// Alias useful at boundaries that describe exceptions by message.
  String get message => reason;

  @override
  String toString() {
    return 'CliLaunchCapabilityException('
        '${cli.value}, $contributionKey): $reason';
  }
}
