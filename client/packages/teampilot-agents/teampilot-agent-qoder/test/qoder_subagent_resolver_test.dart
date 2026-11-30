import 'dart:convert';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';

import 'support/in_memory_filesystem.dart';

const _toolRoot = '/runtime/s1/qoder';
const _parentPath = '$_toolRoot/projects/repo/session-1.jsonl';
const _subagentsDir = '$_toolRoot/projects/repo/session-1/subagents';
const _agentId = 'aExplore-eb74f9097645e429';
const _toolCallId = 'call_3305175539eb4bd09d967d50';

SessionHistoryContext _context(InMemoryFilesystem fs) => SessionHistoryContext(
  fs: fs,
  taskId: 'session-1',
  env: const {},
  transcriptRoots: const [_toolRoot],
  bucket: 'repo',
);

AiToolCallPart _part({String toolCallId = _toolCallId}) => AiToolCallPart(
  toolCallId: toolCallId,
  toolName: 'Agent',
  args: const {'subagent_type': 'Explore'},
);

Future<InMemoryFilesystem> _seed({bool child = true}) async {
  final fs = InMemoryFilesystem();
  await fs.writeString(_parentPath, '{}\n');
  await fs.writeString(
    '$_subagentsDir/agent-$_agentId.meta.json',
    jsonEncode({
      'agentType': 'Explore',
      'toolUseId': _toolCallId,
      'description': 'Inspect the repository',
    }),
  );
  if (child) {
    await fs.writeString(
      '$_subagentsDir/agent-$_agentId.jsonl',
      '{"type":"user","message":{"role":"user","content":"inspect the repo"}}\n'
          '{"type":"assistant","message":{"id":"child-a1","content":[{"type":"text","text":"done"}]}}\n',
    );
  }
  return fs;
}

void main() {
  setUp(ClaudeCompatibleSideResolver.clearMemo);

  for (final flavor in const [QoderFlavor.global, QoderFlavor.cn]) {
    test(
      '${flavor.cli.value} resolves ACP child history by parent tool call id',
      () async {
        final fs = await _seed();
        final capability = QoderAiHistoryCapability(flavor: flavor);

        expect(capability.subagentToolNames, contains('agent'));
        expect(
          await capability.resolveParentTranscriptPath(_context(fs)),
          _parentPath,
        );

        final result = await capability.subagentSideResolver.resolve(
          part: _part(),
          ctx: _context(fs),
          parentHandle: null,
          rootTranscriptPath: null,
        );

        expect(result, isNotNull);
        expect(
          (result!.handle as SubagentFileHandle).path,
          '$_subagentsDir/agent-$_agentId.jsonl',
        );
        expect(result.messages.map((message) => message.role), [
          AiRole.user,
          AiRole.assistant,
        ]);
        expect((result.messages.last.parts.single as AiTextPart).text, 'done');
        expect(
          await capability.subagentSideResolver.fingerprint(
            ctx: _context(fs),
            rootTranscriptPath: null,
          ),
          isNotNull,
        );
      },
    );
  }

  test('parent locator probes the persisted native session id first', () async {
    final fs = await _seed();
    const nativePath = '$_toolRoot/projects/worktree/native-1.jsonl';
    await fs.writeString(nativePath, '{}\n');
    final ctx = SessionHistoryContext(
      fs: fs,
      taskId: 'session-1',
      env: const {},
      transcriptRoots: const [_toolRoot],
      bucket: 'repo',
      persistedNativeId: 'native-1',
    );

    expect(
      await const QoderAiHistoryCapability().resolveParentTranscriptPath(ctx),
      nativePath,
    );
  });

  test('a different tool call cannot open the child transcript', () async {
    final fs = await _seed();

    expect(
      await const QoderAiHistoryCapability().subagentSideResolver.resolve(
        part: _part(toolCallId: 'call-other'),
        ctx: _context(fs),
        parentHandle: null,
        rootTranscriptPath: null,
      ),
      isNull,
    );
  });

  test(
    'tool arguments cannot traverse outside the subagents directory',
    () async {
      final fs = InMemoryFilesystem();
      await fs.writeString(_parentPath, '{}\n');

      expect(
        await const QoderAiHistoryCapability().subagentSideResolver.resolve(
          part: const AiToolCallPart(
            toolCallId: 'call-other',
            toolName: 'Agent',
            args: {'agentId': '../session-1'},
          ),
          ctx: _context(fs),
          parentHandle: null,
          rootTranscriptPath: null,
        ),
        isNull,
      );
    },
  );

  test('missing child transcript resolves to null', () async {
    final fs = await _seed(child: false);

    expect(
      await const QoderAiHistoryCapability().subagentSideResolver.resolve(
        part: _part(),
        ctx: _context(fs),
        parentHandle: null,
        rootTranscriptPath: null,
      ),
      isNull,
    );
  });
}
