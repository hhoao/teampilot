import 'dart:async';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Gemini reads a `GEMINI.md` hierarchical memory file from its config dir;
/// the member role prompt is materialized there for this phase.
final class GeminiPromptCapability
    implements PromptCapability, PromptContributionProvider {
  const GeminiPromptCapability();

  static const toolId = 'gemini';
  static const contextFileName = 'GEMINI.md';

  @override
  String get providerId => toolId;

  @override
  FutureOr<Iterable<PromptContribution>> provide(PromptProviderContext ctx) {
    final member = ctx.member;
    if (member == null || !member.isValid) return const [];
    return [
      PromptContribution(
        id: 'gemini-member-role',
        title: 'Member role',
        scope: PromptScope.member,
        content: MemberRoleProvision.composeRolePrompt(
          member: member,
          forceTeamLeadDelegateMode: ctx.forceTeamLeadDelegateMode,
          mixed: ctx.mixed,
        ).trim(),
        origin: const ContributionOrigin(
          providerId: toolId,
          kind: ResourceOriginKind.cliBuiltIn,
          sourceId: 'gemini-member-role',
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
