import 'dart:io';

import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/services/chat/launch/staging/session_runtime_plan.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'in_memory_filesystem.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';

/// Forces [SeatLaunchConfig.resume] so open-session tests can assert
/// session-id vs resume.
class FixedResumeLifecycleService extends SessionLifecycleService {
  FixedResumeLifecycleService({required this.resume})
    : super(
        cliToolRegistry: AgentCatalog.instance,
        appDataBasePath: Directory.systemTemp.path,
        storage: fakeHomeStorage(),
      );

  final bool resume;

  @override
  Future<PreparedSeatLaunch> prepareShellLaunch({
    required AppSession session,
    required TeamProfile team,
    TeamMemberConfig? member,
    SessionMemberBinding? memberBinding,
    Workspace? workspace,
    Map<String, Map<String, Object?>>? extraMcpServers,
    MemberBusIdleEndpoint? busIdle,
    MemberAgentStatusEndpoint? agentStatus,
  }) async {
    final spec = await super.prepareShellLaunch(
      session: session,
      team: team,
      member: member,
      memberBinding: memberBinding,
      workspace: workspace,
      extraMcpServers: extraMcpServers,
      busIdle: busIdle,
      agentStatus: agentStatus,
    );
    return _withFixedResume(spec);
  }

  @override
  Future<PreparedSeatLaunch> prepareShellLaunchFromEnvironmentPlan({
    required AppSession session,
    required Workspace workspace,
    required SessionRuntimePlan plan,
    TeamProfile? team,
    SessionMemberBinding? memberBinding,
    CliPreset? preset,
    required Map<String, String> environment,
    Map<String, Map<String, Object?>>? extraMcpServers,
    MemberBusIdleEndpoint? busIdle,
    MemberAgentStatusEndpoint? agentStatus,
  }) async {
    final spec = await super.prepareShellLaunchFromEnvironmentPlan(
      session: session,
      workspace: workspace,
      plan: plan,
      team: team,
      memberBinding: memberBinding,
      preset: preset,
      environment: environment,
      extraMcpServers: extraMcpServers,
      busIdle: busIdle,
      agentStatus: agentStatus,
    );
    return _withFixedResume(spec);
  }

  @override
  Future<PreparedSeatLaunch> prepareTeamShellLaunchFromEnvironment({
    required AppSession session,
    required TeamProfile team,
    required TeamMemberConfig member,
    SessionMemberBinding? memberBinding,
    Workspace? workspace,
    required Map<String, String> environment,
    List<String> launchWarnings = const [],
  }) async {
    final spec = await super.prepareTeamShellLaunchFromEnvironment(
      session: session,
      team: team,
      member: member,
      memberBinding: memberBinding,
      workspace: workspace,
      environment: environment,
      launchWarnings: launchWarnings,
    );
    return _withFixedResume(spec);
  }

  PreparedSeatLaunch _withFixedResume(PreparedSeatLaunch launch) {
    final plan = launch.config;
    return (
      config: SeatLaunchConfig(
        env: plan.env,
        resume: resume,
        taskId: plan.taskId,
        createSessionId: resume ? null : plan.taskId,
        resumeSessionId: resume ? plan.taskId : null,
        cliTeamName: plan.cliTeamName,
        memberConfigDir: plan.memberConfigDir,
        resolvedRoots: plan.resolvedRoots,
        warnings: plan.warnings,
      ),
      launchContext: launch.launchContext,
    );
  }
}
