import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_common/teampilot_common.dart'
    show LaunchSecurityPolicy;

import 'launch_target.dart';

/// Protocol-level facts a protocol driver needs to attach to a byte channel.
///
/// This deliberately excludes the agent identity, work target, and transport:
/// those belong to the protocol composition seam, not to a protocol driver.
final class ProtocolSessionContext extends Equatable {
  const ProtocolSessionContext({
    required this.protocol,
    required this.launchPlanDigest,
    required this.securityPolicy,
    this.nativeSession,
  });

  final AgentProtocol protocol;
  final String launchPlanDigest;
  final LaunchSecurityPolicy securityPolicy;
  final NativeSessionHandle? nativeSession;

  @override
  List<Object?> get props => [
    protocol,
    launchPlanDigest,
    securityPolicy,
    nativeSession,
  ];
}
