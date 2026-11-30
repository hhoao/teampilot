import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';

import 'support/in_memory_filesystem.dart';

const _configDir = '/cursor';
const _parentId = 'parent-1';
const _childId = 'child-1';
const _childPath =
    '$_configDir/projects/repo/agent-transcripts/$_parentId/subagents/$_childId.jsonl';

SessionHistoryContext _context(InMemoryFilesystem fs) => SessionHistoryContext(
  fs: fs,
  taskId: 'task-1',
  env: const {'CURSOR_CONFIG_DIR': _configDir},
  transcriptRoots: const [],
  bucket: 'repo',
  persistedNativeId: _parentId,
);

Future<SubagentSideResolveResult?> _resolve(
  InMemoryFilesystem fs, {
  String childId = _childId,
}) => const CursorSideResolver().resolve(
  part: AiToolCallPart(
    toolCallId: 'task-1',
    toolName: 'Task',
    subagentSessionId: childId,
  ),
  ctx: _context(fs),
  parentHandle: null,
  rootTranscriptPath: null,
);

void main() {
  test('ACP child session resolves the parent subagents transcript', () async {
    final fs = InMemoryFilesystem();
    await fs.writeString(
      _childPath,
      '{"role":"user","message":{"content":"inspect the repo"}}\n'
      '{"role":"assistant","message":{"content":"done"}}\n'
      '{"type":"turn_ended","status":"success"}\n',
    );

    final result = await _resolve(fs);

    expect(result, isNotNull);
    expect((result!.handle as SubagentFileHandle).path, _childPath);
    expect(result.messages.map((message) => message.role), [
      AiRole.user,
      AiRole.assistant,
    ]);
    expect(
      (result.messages.first.parts.single as AiTextPart).text,
      'inspect the repo',
    );
  });

  test(
    'ACP child resolver scans session buckets when parent id is absent',
    () async {
      final fs = InMemoryFilesystem();
      await fs.writeString(
        _childPath,
        '{"role":"assistant","message":{"content":"done"}}\n',
      );
      final context = SessionHistoryContext(
        fs: fs,
        taskId: 'task-1',
        env: const {'CURSOR_CONFIG_DIR': _configDir},
        transcriptRoots: const [],
        bucket: 'repo',
      );

      final result = await const CursorSideResolver().resolve(
        part: const AiToolCallPart(
          toolCallId: 'task-1',
          toolName: 'Task',
          subagentSessionId: _childId,
        ),
        ctx: context,
        parentHandle: null,
        rootTranscriptPath: null,
      );

      expect((result!.handle as SubagentFileHandle).path, _childPath);
    },
  );

  test('missing child transcript resolves to null', () async {
    expect(await _resolve(InMemoryFilesystem()), isNull);
  });

  test('child session id cannot traverse directories', () async {
    expect(
      await _resolve(InMemoryFilesystem(), childId: '../parent-1'),
      isNull,
    );
  });
}
