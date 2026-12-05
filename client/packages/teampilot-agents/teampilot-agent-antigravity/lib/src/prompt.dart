import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:teampilot_common/teampilot_common.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Antigravity (Gemini-family) reads project rules from
/// `<config>/rules/*.md` under its fake HOME, so the assembled prompt is
/// materialized there instead of a `GEMINI.md` memory file.
abstract final class AntigravityPromptPaths {
  /// [sessionToolDir]'s own dialect decides the separator: a POSIX work plane
  /// staged from a Windows control plane must not receive `\` segments.
  static String rulesPath(String sessionToolDir, {p.Context? pathContext}) {
    final ctx = pathContext ?? pathContextForDataRoot(sessionToolDir);
    return ctx.join(
      sessionToolDir,
      'home',
      '.gemini',
      'config',
      'rules',
      'teampilot.md',
    );
  }
}

final class AntigravityPromptCapability
    implements PromptCapability, PromptContributionProvider {
  const AntigravityPromptCapability();

  static const toolId = 'antigravity';

  @override
  String get providerId => toolId;

  @override
  FutureOr<Iterable<PromptContribution>> provide(PromptProviderContext ctx) {
    final member = ctx.member;
    if (member == null || !member.isValid) return const [];
    return [
      PromptContribution(
        id: 'antigravity-member-role',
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
          sourceId: 'antigravity-member-role',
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
    if (paths == null || scope == null) {
      return null;
    }
    final toolDir = paths.sessionToolDir(
      scope.workspaceId,
      scope.sessionId,
      toolId,
      memberId: scope.memberId,
    );
    final path = AntigravityPromptPaths.rulesPath(
      toolDir,
      pathContext: paths.pathContext,
    );
    final body = document.content;
    final builder = AgentConfigPlanBuilder(
      fs: paths.fs,
      workRoot: toolDir,
      operationPrefix: toolId,
    );
    if (body.isEmpty) {
      final stat = await paths.fs.stat(path);
      if (!stat.exists) return null;
      builder.removePath(path);
      return builder.build();
    }
    builder.writeText(path, '$body\n');
    return builder.build();
  }
}
