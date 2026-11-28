import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'assemblers/prompt_assembler.dart';
import 'config_plan_applier.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

class PromptHubService {
  const PromptHubService({
    this.registry,
    this.assembler = const PromptAssembler(),
  });

  final AgentCapabilityCatalog? registry;
  final PromptAssembler assembler;

  Future<PromptMaterializeResult> provisionForCli({
    required AgentId cli,
    required PromptMaterializeContext ctx,
    PromptCapability? capability,
    Iterable<PromptContributionProvider>? providers,
  }) async {
    final activeRegistry = registry ?? AgentCatalog.instance;
    final target =
        capability ?? activeRegistry.capability<PromptCapability>(cli);
    final sourceProviders =
        providers ??
        activeRegistry.providersOf<PromptContributionProvider>(cli);
    final assembly = await assembler.assemble(
      context: PromptProviderContext(
        cli: cli,
        scope: ctx.scope,
        member: ctx.member,
        forceTeamLeadDelegateMode: ctx.forceTeamLeadDelegateMode,
        mixed: ctx.mixed,
        pushDelivery: ctx.pushDelivery,
        additionalDirectories: ctx.additionalDirectories,
        memberHome: ctx.memberHome,
        workspaceBaseInfo: ctx.workspaceBaseInfo,
      ),
      providers: sourceProviders,
    );
    if (target == null) {
      if (assembly.document.contributions.isEmpty) {
        return const PromptMaterializeResult();
      }
      final provider = assembly.document.contributions.first.origin;
      throw ResourceAssemblyException([
        ResourceAssemblyError.unsupported(
          resourceKind: ResourceContributionKind.prompt,
          cli: cli,
          providerId: provider.providerId,
          sourceId: provider.sourceId,
          message: 'CLI has no PromptCapability for assembled contributions.',
        ),
      ]);
    }
    final plan = await target.plan(ctx, document: assembly.document);
    if (plan == null || plan.operations.isEmpty) {
      return PromptMaterializeResult(assembly: assembly.assembly);
    }
    final targetFs = ctx.paths?.fs ?? ctx.planTarget;
    if (targetFs == null) {
      throw StateError('Prompt plan for ${cli.value} has no target filesystem');
    }
    final applied = await ConfigPlanApplier(targetFs).apply(plan);
    return PromptMaterializeResult(
      environment: applied.environment,
      written: planWritesContent(plan),
      assembly: assembly.assembly,
    );
  }
}
