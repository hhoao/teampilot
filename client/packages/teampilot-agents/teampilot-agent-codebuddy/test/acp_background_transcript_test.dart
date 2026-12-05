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
