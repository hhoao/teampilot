import 'package:ai_message_core/ai_message_core.dart';

/// Deterministic synthetic transcript for the chat UI bench.
///
/// Same constructor arguments and the same call sequence always produce
/// byte-identical messages, so cost curves stay comparable between runs.
class ChatBenchTranscript {
  ChatBenchTranscript({int seed = 7}) : _seed = seed;

  final int _seed;
  final List<AiMessage> _messages = <AiMessage>[];
  int _messageSeq = 0;
  int _toolSeq = 0;

  String? _streamMessageId;
  String _streamText = '';
  int? _streamPartIndex;

  List<AiMessage> get messages => List<AiMessage>.unmodifiable(_messages);

  /// Full text of the part that [withStreamText] replaces.
  String get streamText => _streamText;

  void userTurn(String text) {
    _messages.add(
      AiMessage(
        id: _nextId(),
        role: AiRole.user,
        parts: <AiMessagePart>[AiTextPart(text: text)],
      ),
    );
  }

  void assistantMarkdown({required int chars, String? initialText}) {
    final text = _corpus(chars);
    final id = _nextId();
    _messages.add(
      AiMessage(
        id: id,
        role: AiRole.assistant,
        parts: <AiMessagePart>[AiTextPart(text: initialText ?? text)],
      ),
    );
    _streamMessageId = id;
    _streamText = text;
    _streamPartIndex = null;
  }

  void toolChain({required int tools}) {
    final id = _nextId();
    final parts = <AiMessagePart>[
      const AiReasoningPart(text: 'Planning the changes.'),
    ];
    for (var i = 0; i < tools; i++) {
      parts.add(_toolPart(i));
    }
    final tail = 'Still inspecting file $tools.';
    parts.add(AiReasoningPart(text: tail));
    _messages.add(AiMessage(id: id, role: AiRole.assistant, parts: parts));
    _streamMessageId = id;
    _streamText = tail;
    _streamPartIndex = parts.length - 1;
  }

  void compaction({int summaryChars = 400}) {
    _messages.add(
      AiMessage(
        id: _nextId(),
        role: AiRole.assistant,
        parts: <AiMessagePart>[
          AiCompactionPart(
            compactionId: 'c${_messages.length}',
            status: AiCompactionStatus.completed,
            summary: _corpus(summaryChars),
          ),
        ],
      ),
    );
  }

  /// Copy of [messages] with the stream target's text replaced by [text].
  List<AiMessage> withStreamText(String text) {
    final targetId = _streamMessageId;
    if (targetId == null) {
      throw StateError('ChatBenchTranscript has no stream target');
    }
    return <AiMessage>[
      for (final message in _messages)
        if (message.id == targetId) _replaceStreamPart(message, text) else message,
    ];
  }

  AiMessage _replaceStreamPart(AiMessage message, String text) {
    final index = _streamPartIndex ?? message.parts.length - 1;
    final parts = List<AiMessagePart>.of(message.parts);
    parts[index] = _streamPartIndex == null
        ? AiTextPart(text: text)
        : AiReasoningPart(text: text);
    return message.copyWith(parts: parts, status: AiMessageStatus.incomplete);
  }

  AiToolCallPart _toolPart(int i) {
    final id = 'tc${_toolSeq++}';
    return switch (i % 3) {
      0 => AiToolCallPart(
        toolCallId: id,
        toolName: 'Read',
        args: <String, Object?>{'file_path': '/repo/lib/src/file$i.dart'},
        status: AiToolCallStatus.complete,
        category: AiToolCallCategory.read,
        result: 'contents of file $i',
      ),
      1 => AiToolCallPart(
        toolCallId: id,
        toolName: 'Edit',
        args: <String, Object?>{
          'file_path': '/repo/lib/src/file$i.dart',
          'old_string': 'a',
          'new_string': 'b',
        },
        status: AiToolCallStatus.complete,
        category: AiToolCallCategory.edit,
        result: 'updated file $i',
      ),
      _ => AiToolCallPart(
        toolCallId: id,
        toolName: 'Bash',
        args: <String, Object?>{'command': 'ls -la /repo/src/$i'},
        status: AiToolCallStatus.complete,
        category: AiToolCallCategory.command,
        result: 'entry $i',
      ),
    };
  }

  String _nextId() => 'm${_seed}_${_messageSeq++}';

  String _corpus(int chars) {
    if (chars <= 0) return '';
    final buffer = StringBuffer();
    while (buffer.length < chars) {
      buffer.write(_block);
    }
    return buffer.toString().substring(0, chars);
  }
}

const String _block = '''
## Section

Some prose with **bold**, `inline code`, and a [link](https://example.com).

- item one
- item two
- item three

```dart
void main() {
  print('hello');
}
```

| key | value |
|-----|-------|
| a   | 1     |
| b   | 2     |

''';
