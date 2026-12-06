import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/src/thread_turns.dart';
import 'package:flutter_test/flutter_test.dart';

AiMessage user(String id, String t) => AiMessage(
  id: id,
  role: AiRole.user,
  parts: [AiTextPart(text: t)],
);
AiMessage asst(String id, String t) => AiMessage(
  id: id,
  role: AiRole.assistant,
  parts: [AiTextPart(text: t)],
);

List<TranscriptEntry> entries(List<AiMessage> messages) => [
  for (final m in messages) MessageEntry(m),
];

void main() {
  test('buildTurns groups trailing assistants under user', () {
    final turns = buildTurns(
      entries([
        user('u1', 'hi'),
        asst('a1', 'yo'),
        asst('a2', 'more'),
        user('u2', 'next'),
        asst('a3', 'ok'),
      ]),
    );
    expect(turns.map((t) => t.id), ['u1', 'u2']);
    expect(turns[0].entryIds, ['u1', 'a1', 'a2']);
    expect(turns[1].entryIds, ['u2', 'a3']);
  });

  test('buildTurns starts orphan assistant as its own turn', () {
    final turns = buildTurns(entries([asst('a0', 'lonely')]));
    expect(turns.single.id, 'a0');
    expect(turns.single.entryIds, ['a0']);
  });

  test('buildTurns makes a block entry its own turn', () {
    final turns = buildTurns([
      MessageEntry(user('u1', 'hi')),
      const BlockEntry(id: 'b1', kind: 'k'),
      MessageEntry(asst('a1', 'yo')),
    ]);
    expect(turns.map((t) => t.id), ['u1', 'b1']);
    expect(turns[0].entryIds, ['u1']);
    expect(turns[1].entryIds, ['b1', 'a1']);
  });

  test('messageContentIdentity changes when text changes', () {
    final a = user('u1', 'hi');
    final b = user('u1', 'hi!');
    expect(messageContentIdentity(a), isNot(messageContentIdentity(b)));
  });

  test('messageContentIdentity changes when only tool args change', () {
    AiMessage toolMsg(Map<String, Object?> args) => AiMessage(
      id: 'a1',
      role: AiRole.assistant,
      parts: [
        AiToolCallPart(
          toolCallId: 'tc1',
          toolName: 'read_file',
          args: args,
        ),
      ],
    );
    expect(
      messageContentIdentity(toolMsg({'path': '/a'})),
      isNot(messageContentIdentity(toolMsg({'path': '/b'}))),
    );
  });

  test('turnContentIdentity stable when ids+parts unchanged', () {
    final es = entries([user('u1', 'hi'), asst('a1', 'yo')]);
    final t = buildTurns(es).single;
    expect(turnContentIdentity(t, es), turnContentIdentity(t, es));
  });

  test('turnContentIdentity accepts a precomputed entry map', () {
    final es = entries([user('u1', 'hi'), asst('a1', 'yo')]);
    final t = buildTurns(es).single;
    final byId = {for (final e in es) e.id: e};
    expect(
      turnContentIdentity(t, es, entryById: byId),
      turnContentIdentity(t, es),
    );
  });

  test('reuseTurnsIfSameMembership returns previous when ids unchanged', () {
    final es = entries([user('u1', 'hi'), asst('a1', 'yo')]);
    final first = buildTurns(es);
    final reused = reuseTurnsIfSameMembership(
      previous: first,
      entries: entries([user('u1', 'CHANGED'), asst('a1', 'yo')]),
    );
    expect(identical(reused, first), isTrue);
  });
}
