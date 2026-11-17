import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/cli/claude/capabilities/history/ai_history_capability.dart';
import 'package:teampilot/services/cli/flashskyai/capabilities/history/ai_history_capability.dart';
import 'package:teampilot/services/storage/storage_failure.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  // The host installs its classifier once at boot (`AppAgentPorts.build`);
  // the capability defaults read it lazily.
  setUpAll(() => AgentHostHooks.isTransportFailure = isStorageTransportFailure);

  // Both hosts must inject `isStorageTransportFailure` into their default
  // side resolver. 1B-7 once silently dropped that wiring; this test makes
  // a missing (or always-false) classifier a hard failure.
  for (final name in const ['claude', 'flashskyai']) {
    test('$name default resolver propagates transport failures', () async {
      final resolver = _hosts()[name]!;
      final ctx = SessionHistoryContext(
        fs: const _TransportClosedFs(),
        taskId: 't1',
        env: const {},
        transcriptRoots: const ['/root'],
        bucket: 'b',
      );
      await expectLater(
        resolver.resolve(
          part: AiToolCallPart(toolCallId: 'c1', toolName: 'agent'),
          ctx: ctx,
          parentHandle: null,
          rootTranscriptPath: '/root/projects/b/t1.jsonl',
        ),
        throwsA(isA<StateError>()),
      );
    });
  }
}

Map<String, SubagentSideResolver> _hosts() => {
  'claude': const ClaudeAiHistoryCapability().subagentSideResolver,
  'flashskyai': const FlashskyaiAiHistoryCapability().subagentSideResolver,
};

/// `isStorageTransportFailure` matches the literal 'transport is closed'
/// (services/storage/storage_failure.dart), so a plain StateError with that
/// text is enough to exercise the injected classifier.
final class _TransportClosedFs implements AgentFileSystem {
  const _TransportClosedFs();

  @override
  p.Context get pathContext => p.posix;

  @override
  Future<AgentFileStat> stat(String path) async =>
      const _Stat(isDirectory: true);

  @override
  Future<String?> readString(String path) async => null;

  @override
  Future<List<int>?> readBytes(String path) async => null;

  @override
  Future<List<int>?> readBytesRange(
    String path,
    int offset,
    int length,
  ) async => null;

  @override
  Future<List<AgentDirEntry>> listDir(String path) async {
    throw StateError('transport is closed: $path');
  }

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];

  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> atomicWrite(String path, String content) async {}

  @override
  Future<void> removeRecursive(String path) async {}
}

/// `_metaDirSig` gates `listDir` behind `stat(dir).isDirectory`, so the fake
/// must report a directory or the transport error is never reached.
final class _Stat implements AgentFileStat {
  const _Stat({this.isDirectory = false});

  @override
  bool get exists => true;
  @override
  bool get isFile => false;
  @override
  final bool isDirectory;
  @override
  int? get size => null;
  @override
  DateTime? get mtime => null;
}
