import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';

/// Minimal [AiHistoryCapability] for loader/locator tests.
final class FakeAiHistoryCapability implements AiHistoryCapability {
  FakeAiHistoryCapability({
    required this.adapter,
    this.locateFn,
    this.lineAppend,
    this.pageReader,
    this.subagentSideResolver = const NullSubagentSideResolver(),
    this.toolResultEnricher = const NoOpToolResultEnricher(),
    this.subagentToolNames = const {},
    this.liveCacheTokenFn,
  });

  @override
  final AiTranscriptAdapter adapter;

  final Future<AiTranscriptBundle?> Function(SessionHistoryContext ctx)?
  locateFn;

  final Future<String?> Function(SessionHistoryContext ctx)? liveCacheTokenFn;

  @override
  Future<AiTranscriptBundle?> locate(SessionHistoryContext ctx) =>
      locateFn?.call(ctx) ?? Future.value(null);

  @override
  final AiTranscriptLineAppend? lineAppend;

  @override
  final AiTranscriptPageReader? pageReader;

  @override
  String get tailFallbackPrefix => 'test';

  @override
  final Set<String> subagentToolNames;

  @override
  final SubagentSideResolver subagentSideResolver;

  @override
  final ToolResultEnricher toolResultEnricher;

  @override
  Future<String?> resolveParentTranscriptPath(
    SessionHistoryContext ctx,
  ) async => null;

  @override
  Future<String?> liveCacheToken(SessionHistoryContext ctx) =>
      liveCacheTokenFn?.call(ctx) ?? Future.value(null);

  @override
  AiTranscriptIncrementalRefresher? get incrementalRefresher => null;

  @override
  Map<String, String> sessionEnv({String? toolRoot}) => const {};

  @override
  ResumeBinding get binding => ResumeBinding.postCaptured;

  @override
  Future<String?> detectNativeId(ResumeContext ctx) async => null;

  static const _resolvers = SharedToolCallResolvers();

  @override
  AiEditToolTargetResolver get editResolver => _resolvers.editResolver;

  @override
  AiToolFileTargetResolver get fileResolver => _resolvers.fileResolver;

  @override
  AiShellToolTargetResolver get shellResolver => _resolvers.shellResolver;

  @override
  AiToolCallCategoryResolver get categoryResolver =>
      _resolvers.categoryResolver;
}

class _FakeHistoryCliTool implements CliToolDefinition {
  const _FakeHistoryCliTool(this.id, this._history);

  final AiHistoryCapability _history;

  @override
  final AgentIdentityRef id;

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [_history];
}

/// Registers a single CLI with the given history capability.
CliToolRegistry fakeAiHistoryRegistry({
  required AgentIdentityRef cli,
  required AiTranscriptAdapter adapter,
  Future<AiTranscriptBundle?> Function(SessionHistoryContext ctx)? locate,
  SubagentSideResolver subagentSideResolver = const NullSubagentSideResolver(),
  ToolResultEnricher toolResultEnricher = const NoOpToolResultEnricher(),
  Set<String> subagentToolNames = const {},
  Future<String?> Function(SessionHistoryContext ctx)? liveCacheToken,
  AiTranscriptLineAppend? lineAppend,
  AiTranscriptPageReader? pageReader,
}) {
  final registry = CliToolRegistry();
  registry.register(
    _FakeHistoryCliTool(
      cli,
      FakeAiHistoryCapability(
        adapter: adapter,
        locateFn: locate,
        lineAppend: lineAppend,
        pageReader: pageReader,
        subagentSideResolver: subagentSideResolver,
        toolResultEnricher: toolResultEnricher,
        subagentToolNames: subagentToolNames,
        liveCacheTokenFn: liveCacheToken,
      ),
    ),
  );
  return registry;
}
