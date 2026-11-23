import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Edge ChatCubit must implement so member materialization can drive connects.
abstract interface class MemberConnector {
  void scheduleMemberConnect(
    TeamProfile team,
    TeamMemberConfig member,
    String sessionId, {
    bool selectMember = true,
  });
}
