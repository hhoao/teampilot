import 'dart:async';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'qoder_flavor.dart';

/// Qoder reads a hierarchical `AGENTS.md` memory file (user-level one lives in
/// the flavor's config-dir env); the member role prompt is materialized there.
final class QoderPromptCapability
    implements PromptCapability, PromptContributionProvider {
  const QoderPromptCapability({this.flavor = QoderFlavor.global});

  final QoderFlavor flavor;

  static const contextFileName = 'AGENTS.md';

  String get toolId => flavor.cli.value;

  @override
  String get providerId => toolId;

  @override
  FutureOr<Iterable<PromptContribution>> provide(PromptProviderContext ctx) {
    final member = ctx.member;
    if (member == null || !member.isValid) return const [];
    final roleId = '$toolId-member-role';
    return [
      PromptContribution(
        id: roleId,
        title: 'Member role',
        scope: PromptScope.member,
        content: MemberRoleProvision.composeRolePrompt(
          member: member,
          forceTeamLeadDelegateMode: ctx.forceTeamLeadDelegateMode,
          mixed: ctx.mixed,
        ).trim(),
        origin: ContributionOrigin(
          providerId: toolId,
          kind: ResourceOriginKind.cliBuiltIn,
          sourceId: roleId,
        ),
      ),
    ];
  }

  @override
  Future<ApplyPlan?> plan(
    PromptMaterializeContext ctx, {
    required PromptDocument document,
  }) async {
    final paths = ctx.paths;
    final scope = ctx.scope;
    final member = ctx.member;
    if (paths == null || scope == null || member == null || !member.isValid) {
      return null;
    }
    final prompt = document.content;
    if (prompt.isEmpty) return null;
    final configDir = paths.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    final plan = AgentConfigPlanBuilder(
      fs: paths.fs,
      workRoot: configDir,
      operationPrefix: toolId,
    )..writeText(paths.joinWork(configDir, contextFileName), '$prompt\n');
    return plan.build();
  }
}
