import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:async';

final class FlashskyaiPromptCapability
    implements PromptCapability, PromptContributionProvider {
  const FlashskyaiPromptCapability();

  static const toolId = 'flashskyai';

  @override
  String get providerId => toolId;

  @override
  FutureOr<Iterable<PromptContribution>> provide(PromptProviderContext ctx) {
    final member = ctx.member;
    if (member == null || !member.isValid) return const [];
    return [
      PromptContribution(
        id: 'flashskyai-member-role',
        title: 'Member role',
        scope: PromptScope.member,
        content: MemberRoleProvision.composeRolePrompt(
          member: member,
          forceTeamLeadDelegateMode:
              TeamMemberNaming.isTeamLead(member) &&
              ctx.forceTeamLeadDelegateMode,
          mixed: ctx.mixed,
        ),
        origin: const ContributionOrigin(
          providerId: toolId,
          kind: ResourceOriginKind.cliBuiltIn,
          sourceId: 'flashskyai-member-role',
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
    final memberToolDir = paths.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    final rolePath = MemberRoleProvision.rolePromptPath(memberToolDir, member);
    final body = document.content;
    final builder = AgentConfigPlanBuilder(
      fs: paths.fs,
      workRoot: memberToolDir,
      operationPrefix: toolId,
    );
    if (body.isEmpty) {
      final stat = await paths.fs.stat(rolePath);
      if (!stat.exists) return null;
      builder.removePath(rolePath);
      return builder.build();
    }
    builder
      ..writeText(rolePath, '$body\n')
      ..addEnvironment(
        MemberRoleProvision.appendSystemPromptFileEnvKey,
        rolePath,
      );
    return builder.build();
  }
}
