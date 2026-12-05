import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test(
    'ResumeContext.fs is the port type and accepts a host Filesystem value',
    () {
      const ctx = ResumeContext(
        fs: _Fs(),
        toolValue: 'claude',
        taskId: 't1',
        env: {},
        transcriptRoots: ['/root'],
        bucket: 'b',
      );
      final AgentFileSystem fs = ctx.fs;
      expect(fs.pathContext, p.posix);
    },
  );

  test('AiHistoryCapability is an AgentCapability', () {
    // Static assignability: the migrated contract still satisfies the marker
    // the app's CliToolDefinition.capabilities (Iterable<CliCapability>) uses.
    expect(
      const _Cap() is AgentCapability, // ignore: unnecessary_type_check
      isTrue,
      reason: 'AiHistoryCapability must implement AgentCapability',
    );
  });
}

final class _Cap implements AiHistoryCapability {
  const _Cap();

  @override
  Future<AiTranscriptBundle?> locate(SessionHistoryContext ctx) async => null;
  @override
  AiTranscriptAdapter get adapter => throw UnimplementedError();
  @override
  AiTranscriptLineAppend? get lineAppend => null;
  @override
  AiTranscriptPageReader? get pageReader => null;
  @override
  String get tailFallbackPrefix => '';
  @override
  Set<String> get subagentToolNames => const {};
  @override
  SubagentSideResolver get subagentSideResolver => throw UnimplementedError();
  @override
  ToolResultEnricher get toolResultEnricher => throw UnimplementedError();
  @override
  Future<String?> resolveParentTranscriptPath(
    SessionHistoryContext ctx,
  ) async => null;
  @override
  Future<String?> liveCacheToken(SessionHistoryContext ctx) async => null;
  @override
  AiTranscriptIncrementalRefresher? get incrementalRefresher => null;
  @override
  Map<String, String> sessionEnv({String? toolRoot}) => const {};
  @override
  ResumeBinding get binding => ResumeBinding.postCaptured;
  @override
  Future<String?> detectNativeId(ResumeContext ctx) async => null;
  @override
  AiEditToolTargetResolver get editResolver => throw UnimplementedError();
  @override
  AiToolFileTargetResolver get fileResolver => throw UnimplementedError();
  @override
  AiShellToolTargetResolver get shellResolver => throw UnimplementedError();
  @override
  AiToolCallCategoryResolver get categoryResolver => throw UnimplementedError();
}

final class _Fs implements AgentFileSystem {
  const _Fs();
  @override
  PathAddressing get addressing => PathAddressing.posix;
  @override
  Future<AgentFileStat> stat(String path) async => throw UnimplementedError();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(String p, int o, int l) async => null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];

  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> atomicWrite(String path, String content) async {}

  @override
  Future<void> removeRecursive(String path) async {}
}
