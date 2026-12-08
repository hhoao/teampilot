import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';

import 'support/in_memory_filesystem.dart';

const _toolDir = '/runtime/codebuddy';
const _sessionId = 'session-1';
const _path = '$_toolDir/projects/repo/$_sessionId.jsonl';

const _firstTurn =
    '{"id":"m1","timestamp":1730000000000,"type":"message","role":"user",'
    '"content":[{"type":"input_text","text":"run"}]}\n'
    '{"id":"r1","timestamp":1730000001000,"type":"reasoning",'
    '"content":[],"rawContent":[{"type":"reasoning_text","text":"look first"}]}\n'
    '{"id":"c1","timestamp":1730000002000,"type":"function_call",'
    '"name":"Bash","callId":"call-1","arguments":"{\\"command\\":\\"ls\\"}"}\n'
    '{"id":"c2","timestamp":1730000003000,"type":"function_call_result",'
    '"name":"Bash","callId":"call-1","status":"completed",'
    '"output":{"type":"text","text":"a.dart"}}\n'
    '{"id":"m2","timestamp":1730000004000,"type":"message","role":"assistant",'
    '"content":[{"type":"output_text","text":"Started"}]}\n';

const _resumed =
    '{"id":"m3","timestamp":1730000005000,"type":"message","role":"assistant",'
    '"content":[{"type":"output_text","text":"All tests passed"}]}\n';

/// Agent-injected user turns: background-task notification, compaction
/// summary and its auto-continue prompt. All share `role: user`.
const _synthetic =
    '{"id":"n1","timestamp":1730000006000,"type":"message","role":"user",'
    '"providerData":{"isMeta":true,"__codebuddyInteractionType":"notification"},'
    '"content":[{"type":"input_text","text":"<task-notification>\\n'
    '<task-id>YBQLoF</task-id>\\n</task-notification>"}]}\n'
    '{"id":"s1","timestamp":1730000007000,"type":"message","role":"user",'
    '"providerData":{"isCompactInternal":true,"isSummary":true},'
    '"content":[{"type":"input_text","text":"<conversation_history_summary>\\n'
    'Summary: earlier work"}]}\n'
    '{"id":"s2","timestamp":1730000008000,"type":"message","role":"user",'
    '"providerData":{"isCompactInternal":true,"isCompactContinue":true},'
    '"content":[{"type":"input_text",'
    '"text":"请根据上方的上下文摘要继续对话，保持与摘要前相同的详细程度和帮助水平。"}]}\n'
    '{"id":"m4","timestamp":1730000009000,"type":"message","role":"assistant",'
    '"content":[{"type":"output_text","text":"Resumed"}]}\n';

/// A real user turn that carries an image: the CLI prepends a `tool-hint`
/// system reminder next to the operator's text.
const _imageTurn =
    '{"id":"u1","timestamp":1730000010000,"type":"message","role":"user",'
    '"providerData":{"startsNewUserRequest":true,"agent":"cli"},'
    '"content":['
    '{"type":"input_text","text":"<system-reminder data-role=\\"tool-hint\\"> '
    'Called the Read tool with the following input: '
    '{\\"file_path\\":\\"/tmp/a.png\\"} </system-reminder>"},'
    '{"type":"image_blob_ref","blobId":"b1"},'
    '{"type":"input_text","text":"why does this show up"}]}\n';

void main() {
  test('tails the CLI transcript and coalesces one assistant run', () async {
    final fs = InMemoryFilesystem();
    await fs.writeString(_path, _firstTurn);
    final source = CodebuddyAcpBackgroundTranscriptSource(
      fs: fs,
      sessionToolDir: _toolDir,
      sessionId: _sessionId,
    );

    final first = await source.refresh();
    expect(first, isNotNull);
    expect(first!.changed, isTrue);
    expect(first.messages.map((message) => message.role), [
      AiRole.user,
      AiRole.assistant,
    ]);

    final assistant = first.messages.last;
    expect(_textOf(assistant), 'Started');
    expect(
      assistant.parts.whereType<AiReasoningPart>().single.text,
      'look first',
    );
    final tool = assistant.parts.whereType<AiToolCallPart>().single;
    expect(tool.toolCallId, 'call-1');
    expect(tool.toolName, 'Bash');
    expect(tool.args?['command'], 'ls');
    expect(tool.result, 'a.dart');

    final unchanged = await source.refresh();
    expect(unchanged!.changed, isFalse);

    await fs.appendString(_path, _resumed);
    final second = await source.refresh();
    expect(second, isNotNull);
    expect(second!.changed, isTrue);
    expect(second.messages, hasLength(2));
    expect(_textOf(second.messages.last), contains('All tests passed'));
  });

  test('drops agent-injected user turns from the tail', () async {
    final fs = InMemoryFilesystem();
    await fs.writeString(_path, '$_firstTurn$_synthetic');
    final source = CodebuddyAcpBackgroundTranscriptSource(
      fs: fs,
      sessionToolDir: _toolDir,
      sessionId: _sessionId,
    );

    final result = await source.refresh();
    expect(result, isNotNull);
    expect(result!.messages.map((message) => message.role), [
      AiRole.user,
      AiRole.assistant,
    ]);
    expect(_textOf(result.messages.first), 'run');
    expect(_allText(result.messages), isNot(contains('task-notification')));
    expect(
      _allText(result.messages),
      isNot(contains('conversation_history_summary')),
    );
    expect(_allText(result.messages), isNot(contains('请根据上方')));
    expect(_allText(result.messages), contains('Resumed'));
  });

  test('drops a tool-hint system reminder from a real user turn', () async {
    final fs = InMemoryFilesystem();
    await fs.writeString(_path, _imageTurn);
    final source = CodebuddyAcpBackgroundTranscriptSource(
      fs: fs,
      sessionToolDir: _toolDir,
      sessionId: _sessionId,
    );

    final result = await source.refresh();
    expect(result, isNotNull);
    final user = result!.messages.single;
    expect(user.role, AiRole.user);
    expect(_textOf(user), 'why does this show up');
  });

  test('returns null when the transcript has not been written yet', () async {
    final source = CodebuddyAcpBackgroundTranscriptSource(
      fs: InMemoryFilesystem(),
      sessionToolDir: _toolDir,
      sessionId: _sessionId,
    );

    expect(await source.refresh(), isNull);
  });
}

String _textOf(AiMessage message) => [
  for (final part in message.parts)
    if (part is AiTextPart) part.text,
].join();

String _allText(Iterable<AiMessage> messages) =>
    messages.map(_textOf).join('\n');
