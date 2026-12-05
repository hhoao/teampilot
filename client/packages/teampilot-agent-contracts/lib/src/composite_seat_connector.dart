import 'apply_plan.dart';
import 'apply_ports.dart';
import 'byte_transport.dart';
import 'launch_plan_resolver.dart';
import 'protocol_driver.dart';
import 'protocol_session_context.dart';
import 'runtime_ports.dart';
import 'seat_binding.dart';

final class CompositeSeatConnector implements SeatConnector {
  CompositeSeatConnector({
    required this.transport,
    required this.driver,
    required this.launchPlanResolver,
    required this.planApplier,
  });

  final ByteTransport transport;
  final ProtocolDriver driver;
  final LaunchPlanResolver launchPlanResolver;
  final PlanApplier planApplier;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async {
    final plan = launchPlanResolver.resolve(binding);
    if (plan.digest != binding.launchPlanDigest ||
        plan.intent.agentId != binding.agentId ||
        plan.intent.protocol != binding.protocol ||
        plan.intent.transport != binding.transport ||
        plan.intent.target != binding.workTarget ||
        plan.security.policy != binding.securityPolicy ||
        plan.intent.provider != binding.launchSnapshot.provider ||
        plan.intent.model != binding.launchSnapshot.model) {
      throw StateError('SeatBinding does not match LaunchPlan');
    }
    final config = plan.config;
    if (config is! ApplyPlan) {
      throw StateError('LaunchPlan config must be an ApplyPlan');
    }
    final applied = await planApplier.apply(config);
    if (applied.status == ApplyStatus.needsRecovery) {
      throw StateError('LaunchPlan config requires recovery');
    }
    final channel = await transport.open(plan.spawn);
    final context = ProtocolSessionContext(
      protocol: binding.protocol,
      launchPlanDigest: binding.launchPlanDigest,
      securityPolicy: binding.securityPolicy,
      nativeSession: binding.nativeSession,
    );
    try {
      return await driver.attach(channel, context);
    } on Object catch (attachError, attachStackTrace) {
      try {
        await channel.close();
      } on Object {
        // Cleanup failure must not mask the original protocol attach error.
      }
      Error.throwWithStackTrace(attachError, attachStackTrace);
    }
  }
}
