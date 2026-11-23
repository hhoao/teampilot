import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../models/team_config.dart';
import '../team_config/team_clone_service.dart';

/// Resolved expert capability pack: persona + installed global-library ids.
class ExpertCapabilityPack {
  const ExpertCapabilityPack({
    required this.member,
    required this.bundle,
    this.failedDeps = const [],
  });

  final TeamMemberConfig member;
  final ConfigBundle bundle;
  final List<DependencyFailure> failedDeps;

  bool get hasFailures => failedDeps.isNotEmpty;
}
