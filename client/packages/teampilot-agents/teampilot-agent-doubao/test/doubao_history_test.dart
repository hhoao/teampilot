import 'dart:convert';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'support/memory_fs.dart';

void main() {
  const history = DoubaoAiHistoryCapability();

  test('detectNativeId reads conversation-id without extra whitespace', () async {
    final fs = MemoryFs()
      ..files['/session/conversation-id'] = 'conv-7';
    final id = await history.detectNativeId(
      ResumeContext(
        fs: fs,
        toolValue: 'doubao',
        taskId: 'task',
        env: const {'DOUBAO_SESSION_DIR': '/session'},
        transcriptRoots: const [],
        bucket: '',
      ),
    );
    expect(id, 'conv-7');
    expect(history.binding, ResumeBinding.postCaptured);
    expect(history.tailFallbackPrefix, 'doubao');
  });

  test('parse accepts adapter jsonl and export query/response arrays', () async {
    final messages = await history.adapter.parse(
      AiTranscriptBundle(
        adapterId: 'doubao',
        fragments: [
          AiTranscriptFragment(
            name: 'doubao-transcript.jsonl',
            bytes: utf8.encode(
              '${jsonEncode({'role': 'user', 'text': 'hi'})}\n'
              '${jsonEncode({'role': 'assistant', 'text': 'yo'})}\n',
            ),
          ),
          AiTranscriptFragment(
            name: 'export.json',
            bytes: utf8.encode(
              jsonEncode([
                {'query': 'q', 'response': 'a'},
              ]),
            ),
          ),
        ],
      ),
    );
    expect(messages.map((message) => message.id), [
      'doubao-0',
      'doubao-1',
      'doubao-0',
      'doubao-1',
    ]);
    expect(
      messages.map((message) => (message.parts.single as AiTextPart).text),
      ['hi', 'yo', 'q', 'a'],
    );
    expect(messages[2].role, AiRole.user);
    expect(messages[3].role, AiRole.assistant);
  });

  test('locate returns the session transcript bytes', () async {
    final fs = MemoryFs()
      ..files['/session/doubao-transcript.jsonl'] = '{"role":"user","text":"hi"}\n';
    final bundle = await history.locate(
      SessionHistoryContext(
        fs: fs,
        taskId: 'task',
        env: const {'DOUBAO_SESSION_DIR': '/session'},
        transcriptRoots: const [],
        bucket: '',
      ),
    );
    expect(bundle?.adapterId, 'doubao');
    expect(utf8.decode(bundle!.fragments.single.bytes), contains('"hi"'));
  });

  test('usage discovery stays empty', () async {
    const usage = DoubaoSessionUsageCapability();
    final ctx = UsageScanContext(
      fs: MemoryFs(),
      cli: const AgentId('doubao'),
      env: const {},
      transcriptRoots: const [],
      taskId: 'task',
      nativeSessionId: '',
      sessionId: 's',
      memberId: 'm',
      teamId: 't',
      workingDirectory: '/work',
      appDataRoot: '/data',
    );
    expect(await usage.discoverUsageSources(ctx), isEmpty);
    final scanned = await usage.scanUsageSource(
      ctx: ctx,
      source: const SessionUsageSource(
        id: 'none',
        kind: UsageSourceKind.jsonl,
        path: '/missing',
        sessionId: 's',
        memberId: 'm',
        teamId: 't',
      ),
      cursor: null,
    );
    expect(scanned.events, isEmpty);
    expect(scanned.nextCursor, UsageCursor.empty);
  });
}
