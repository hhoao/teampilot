import 'package:teampilot/services/resource/config_plan_applier.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Plans and applies a capability MCP merge the way production provisioning
/// does.
Future<void> applyMcpConfig(
  McpCapability capability, {
  required AgentFileSystem fs,
  required String configDir,
  required List<McpServerSpec> servers,
}) async {
  final plan = await capability.planConfig(
    fs: fs,
    configDir: configDir,
    servers: servers,
  );
  await ConfigPlanApplier(fs as AgentWritableFileSystem).apply(plan);
}

/// Plans and applies a capability credential merge the way provisioning does.
Future<void> applyMcpCredentials(
  McpCapability capability, {
  required AgentFileSystem fs,
  required String appConfigDir,
  required String sessionConfigDir,
  String? fallbackAppConfigDir,
}) async {
  final plan = await capability.planAppCredentials(
    fs: fs,
    appConfigDir: appConfigDir,
    sessionConfigDir: sessionConfigDir,
    fallbackAppConfigDir: fallbackAppConfigDir,
  );
  if (plan == null) return;
  await ConfigPlanApplier(fs as AgentWritableFileSystem).apply(plan);
}

/// Plans and applies a prompt capability the way the host prompt hub does.
Future<PromptMaterializeResult> materializePrompt(
  PromptCapability capability,
  PromptMaterializeContext ctx, {
  required PromptDocument document,
}) async {
  final plan = await capability.plan(ctx, document: document);
  if (plan == null || plan.operations.isEmpty) {
    return const PromptMaterializeResult();
  }
  final fs = ctx.paths?.fs ?? ctx.planTarget;
  if (fs == null) {
    throw StateError('Prompt plan has no target filesystem');
  }
  final result = await ConfigPlanApplier(fs).apply(plan);
  return PromptMaterializeResult(
    environment: result.environment,
    written: planWritesContent(plan),
  );
}
