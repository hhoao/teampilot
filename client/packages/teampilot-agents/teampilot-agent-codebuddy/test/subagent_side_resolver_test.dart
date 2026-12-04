import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';

import 'support/in_memory_filesystem.dart';

const _configDir = '/runtime/codebuddy';
const _project = '$_configDir/projects/repo';
const _parentId = 'parent-1';
const _childId = 'agent-94612950-aaaa';
const _childPath = '$_project/$_parentId/subagents/$_childId.jsonl';

const _childTranscript =
    '{"id":"m1","timestamp":1730000000000,"type":"message","role":"user",'
    '"content":[{"type":"input_text","text":"inspect the repo"}]}\n'
    '{"id":"r1","timestamp":1730000001000,"type":"reasoning",'
    '"content":[],"rawContent":[{"type":"reasoning_text","text":"look first"}]}\n'
    '{"id":"c1","timestamp":1730000002000,"type":"function_call",'
    '"name":"Read","callId":"call-1","arguments":"{\\"file_path\\":\\"a.dart\\"}"}\n'
    '{"id":"c2","timestamp":1730000003000,"type":"function_call_result",'
    '"name":"Read","callId":"call-1","status":"completed",'
    '"output":{"type":"text","text":"file body"}}\n'
    '{"id":"m2","timestamp":1730000004000,"type":"message","role":"assistant",'
    '"content":[{"type":"output_text","text":"done"}]}\n';

SessionHistoryContext _context(
  InMemoryFilesystem fs, {
  String parentId = _parentId,
}) => SessionHistoryContext(
  fs: fs,
  taskId: 'task-1',
  env: const {CodebuddyAcpCapability.configDirEnvKey: _configDir},
  transcriptRoots: const [_configDir],
  bucket: 'repo',
  persistedNativeId: parentId,
);

AiToolCallPart _part({String? subagentSessionId, Object? result}) =>
    AiToolCallPart(
      toolCallId: 'call-parent',
      toolName: 'task',
      subagentSessionId: subagentSessionId,
      result: result,
    );

Future<InMemoryFilesystem> _seed(String path) async {
  final fs = InMemoryFilesystem();
  await fs.writeString(path, _childTranscript);
  return fs;
}

void main() {
  test('resolves a child transcript by the bound subagent session id', () async {
    final fs = await _seed(_childPath);
    const resolver = CodebuddySideResolver();

    final result = await resolver.resolve(
      part: _part(subagentSessionId: _childId),
      ctx: _context(fs),
      parentHandle: null,
      rootTranscriptPath: null,
    );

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

    final assistant = result.messages.last;
    expect(
      assistant.parts.whereType<AiReasoningPart>().single.text,
      'look first',
    );
    final tool = assistant.parts.whereType<AiToolCallPart>().single;
    expect(tool.toolCallId, 'call-1');
    expect(tool.toolName, 'Read');
    expect(tool.args, const {'file_path': 'a.dart'});
    expect(tool.status, AiToolCallStatus.complete);
    expect(tool.result, 'file body');
    expect(
      assistant.parts.whereType<AiTextPart>().single.text,
      'done',
    );
    expect(
      assistant.createdAt,
      DateTime.fromMillisecondsSinceEpoch(1730000001000, isUtc: true),
    );
  });

  test('falls back to [Agent ID] in the tool result', () async {
    final fallbackPath = '$_project/other-parent/subagents/$_childId.jsonl';
    final fs = await _seed(fallbackPath);
    const resolver = CodebuddySideResolver();

    final result = await resolver.resolve(
      part: _part(result: '[Agent ID: $_childId]'),
      ctx: _context(fs, parentId: 'missing-parent'),
      parentHandle: null,
      rootTranscriptPath: null,
    );

    expect(result, isNotNull);
    expect((result!.handle as SubagentFileHandle).path, fallbackPath);
  });

  test('missing child transcript resolves to null', () async {
    final fs = InMemoryFilesystem();
    const resolver = CodebuddySideResolver();

    expect(
      await resolver.resolve(
        part: _part(subagentSessionId: _childId),
        ctx: _context(fs),
        parentHandle: null,
        rootTranscriptPath: null,
      ),
      isNull,
    );
  });

  test('fingerprint tracks child transcript size', () async {
    final fs = await _seed(_childPath);
    const resolver = CodebuddySideResolver();

    final fingerprint = await resolver.fingerprint(
      ctx: _context(fs),
      rootTranscriptPath: null,
    );

    expect(fingerprint, contains('$_childId.jsonl'));
    expect(fingerprint, contains('${_childTranscript.length}'));
  });

  test('incomplete status stays incomplete after history finalize', () {
    final messages = parseCodebuddySubagentTranscript(
      '{"id":"c1","type":"function_call","name":"Bash","callId":"call-1",'
      '"arguments":"{}"}\n'
      '{"id":"c2","type":"function_call_result","name":"Bash",'
      '"callId":"call-1","status":"incomplete","output":{"type":"text",'
      '"text":"cut off"}}\n',
    );

    final tool = messages.single.parts.whereType<AiToolCallPart>().single;
    expect(tool.status, AiToolCallStatus.incomplete);
    expect(tool.result, 'cut off');
  });
}
